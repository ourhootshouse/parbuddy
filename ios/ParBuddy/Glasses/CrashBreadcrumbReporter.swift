import Foundation
import MetricKit

/// Captures MetricKit diagnostics plus uncaught exception / fatal signal breadcrumbs
/// and uploads them on the next launch.
final class CrashBreadcrumbReporter: NSObject, MXMetricManagerSubscriber {
    static let shared = CrashBreadcrumbReporter()

    private static var breadcrumbURL: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let folder = dir.appendingPathComponent("ParBuddyDiagnostics", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder.appendingPathComponent("crash-breadcrumb.txt")
    }

    private static var metricKitURL: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let folder = dir.appendingPathComponent("ParBuddyDiagnostics", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder.appendingPathComponent("metrickit-diagnostic.txt")
    }

    private static var breadcrumbPathCString: UnsafeMutablePointer<CChar>?
    private var installed = false

    /// Non-nil when a crash report from a previous run was found on this launch.
    @MainActor private(set) var lastLaunchCrashSummary: String?

    @MainActor
    func installAndCheckPreviousCrash() {
        guard !installed else { return }
        installed = true

        // 1. Check for previous crash breadcrumb or MetricKit diagnostic
        var parts: [String] = []
        if let text = try? String(contentsOf: Self.breadcrumbURL, encoding: .utf8), !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            parts.append(text.trimmingCharacters(in: .whitespacesAndNewlines))
            try? FileManager.default.removeItem(at: Self.breadcrumbURL)
        }
        if let mk = try? String(contentsOf: Self.metricKitURL, encoding: .utf8), !mk.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            parts.append(mk.trimmingCharacters(in: .whitespacesAndNewlines))
            try? FileManager.default.removeItem(at: Self.metricKitURL)
        }
        if !parts.isEmpty {
            let summary = String(parts.joined(separator: "\n---\n").prefix(3800))
            lastLaunchCrashSummary = summary
            PairingDiagnostics.shared.log("Previous launch crash detected: \(summary.prefix(240))")
            Task {
                _ = await DiagnosticsUploader.shared.uploadCrashReport(summary)
            }
        }

        // 2. Prepare path buffer for async-signal-safe signal handler
        let path = Self.breadcrumbURL.path
        Self.breadcrumbPathCString = strdup(path)

        // 3. Uncaught Objective-C / NSException handler
        NSSetUncaughtExceptionHandler { exception in
            let stack = exception.callStackSymbols.prefix(15).joined(separator: "\n")
            let text = "Uncaught NSException: \(exception.name.rawValue) — \(exception.reason ?? "no reason")\n\(stack)"
            try? text.write(to: CrashBreadcrumbReporter.breadcrumbURL, atomically: true, encoding: .utf8)
        }

        // 4. Fatal POSIX signal breadcrumb handler (re-raises default after writing)
        let signals: [Int32] = [SIGABRT, SIGILL, SIGSEGV, SIGFPE, SIGBUS, SIGTRAP]
        for sig in signals {
            signal(sig) { sigNum in
                if let cPath = CrashBreadcrumbReporter.breadcrumbPathCString {
                    let fd = open(cPath, O_WRONLY | O_CREAT | O_TRUNC, 0o644)
                    if fd >= 0 {
                        var buf: [UInt8] = Array("Fatal signal received: ".utf8)
                        let code = max(0, min(99, Int(sigNum)))
                        if code >= 10 { buf.append(UInt8(48 + (code / 10))) }
                        buf.append(UInt8(48 + (code % 10)))
                        buf.append(10)
                        buf.withUnsafeBufferPointer { ptr in
                            if let base = ptr.baseAddress { _ = write(fd, base, ptr.count) }
                        }
                        close(fd)
                    }
                }
                signal(sigNum, SIG_DFL)
                raise(sigNum)
            }
        }

        // 5. MetricKit subscriber for OS-level crash/hang diagnostics
        MXMetricManager.shared.add(self)
    }

    func didReceive(_ payloads: [MXDiagnosticPayload]) {
        var lines: [String] = []
        for payload in payloads {
            if let crashes = payload.crashDiagnostics, !crashes.isEmpty {
                for c in crashes.prefix(3) {
                    let meta = c.metaData
                    lines.append("MetricKit crash: version=\(meta.applicationBuildVersion) os=\(meta.osVersion) signal=\(c.signal?.intValue ?? -1) code=\(c.exceptionCode?.intValue ?? -1) reason=\(c.terminationReason ?? "none")")
                }
            }
            if let hangs = payload.hangDiagnostics, !hangs.isEmpty {
                for h in hangs.prefix(2) {
                    lines.append("MetricKit hang: duration=\(h.hangDuration.value) \(h.hangDuration.unit.symbol)")
                }
            }
            if let cpu = payload.cpuExceptionDiagnostics, !cpu.isEmpty {
                for c in cpu.prefix(2) {
                    lines.append("MetricKit CPU exception: totalTime=\(c.totalCPUTime.value)")
                }
            }
        }
        guard !lines.isEmpty else { return }
        let summary = lines.joined(separator: "\n")
        try? summary.write(to: Self.metricKitURL, atomically: true, encoding: .utf8)
        Task { @MainActor in
            PairingDiagnostics.shared.log("MetricKit diagnostic received: \(lines.first ?? "")")
            _ = await DiagnosticsUploader.shared.uploadCrashReport(summary)
        }
    }
}
