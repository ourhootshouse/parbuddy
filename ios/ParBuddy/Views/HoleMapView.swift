import MapKit
import SwiftUI

struct HoleMapView: View {
    @ObservedObject var session: RoundSession
    var recenterToken: Int
    @State private var position: MapCameraPosition = .automatic

    var body: some View {
        MapReader { proxy in
            Map(position: $position, interactionModes: [.pan, .zoom, .rotate]) {
                ForEach(session.holeHazards) { callout in
                    if callout.hazard.polygon.count >= 3 {
                        MapPolygon(coordinates: callout.hazard.polygon.map(\.coordinate))
                            .foregroundStyle(
                                callout.hazard.kind == .water
                                    ? Color(hex: "38BDF8").opacity(0.32)
                                    : PBTheme.amber.opacity(0.28)
                            )
                            .stroke(
                                callout.hazard.kind == .water
                                    ? Color(hex: "38BDF8").opacity(0.85)
                                    : PBTheme.amber.opacity(0.85),
                                lineWidth: 1.5
                            )
                    }
                    Annotation(callout.hazard.kind.title, coordinate: callout.hazard.center.coordinate) {
                        Text("\(callout.frontDistance)/\(callout.carryDistance)")
                            .font(.pbNumber(11, weight: .heavy))
                            .foregroundStyle(callout.hazard.kind == .water ? Color(hex: "BAE6FD") : PBTheme.amber)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 3)
                            .background(Color.black.opacity(0.75), in: Capsule())
                    }
                }
                ForEach(session.layupOptions) { layup in
                    Annotation("Layup \(layup.leaveDistance)", coordinate: layup.coordinate.coordinate) {
                        Text("\(layup.leaveDistance)")
                            .font(.pbNumber(10, weight: .heavy))
                            .foregroundStyle(PBTheme.sage)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(PBTheme.card.opacity(0.88), in: Capsule())
                            .overlay(Capsule().stroke(PBTheme.sage.opacity(0.5), lineWidth: 1))
                    }
                }
                if let hole = session.currentHole, let player = session.playerCoordinate {
                    if let activeShot = session.activeTrackedShot {
                        MapPolyline(coordinates: [activeShot.start.coordinate, player.coordinate])
                            .stroke(PBTheme.amber, style: StrokeStyle(lineWidth: 2.5, dash: [6, 4]))
                        Annotation("Shot", coordinate: activeShot.start.coordinate) {
                            Text(activeShot.clubShortName)
                                .font(.system(size: 11, weight: .heavy))
                                .foregroundStyle(PBTheme.onPrimary)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 4)
                                .background(PBTheme.primaryFill, in: Capsule())
                        }
                    }
                    let pin = hole.green.center.coordinate
                    let playerCoord = player.coordinate
                    if let waypoint = session.waypoint {
                        let way = waypoint.coordinate
                        MapPolyline(coordinates: [playerCoord, way])
                            .stroke(Color.white.opacity(0.92), lineWidth: 3)
                        MapPolyline(coordinates: [way, pin])
                            .stroke(Color.white.opacity(0.92), lineWidth: 3)
                        if let split = session.targetSplit {
                            Annotation("Carry", coordinate: GeoMath.midpoint(player, waypoint).coordinate) {
                                DistanceBubble(value: split.playerToWaypoint, unit: split.unit)
                            }
                            Annotation("Approach", coordinate: GeoMath.midpoint(waypoint, hole.green.center).coordinate) {
                                DistanceBubble(value: split.waypointToPin, unit: split.unit)
                            }
                        }
                        Annotation("Target", coordinate: way) {
                            TargetReticle()
                                .gesture(
                                    DragGesture(coordinateSpace: .global)
                                        .onChanged { value in
                                            if let coordinate = proxy.convert(value.location, from: .global) {
                                                session.moveWaypoint(to: LatLon(lat: coordinate.latitude, lon: coordinate.longitude))
                                            }
                                        }
                                )
                        }
                    }
                    Annotation("Player", coordinate: playerCoord) {
                        Circle()
                            .fill(PBTheme.coral)
                            .frame(width: 16, height: 16)
                            .overlay(Circle().stroke(.white, lineWidth: 2))
                            .shadow(color: .black.opacity(0.35), radius: 3, y: 1)
                    }
                    Annotation("Pin", coordinate: pin) {
                        Image(systemName: "flag.fill")
                            .font(.system(size: 18, weight: .bold))
                            .foregroundStyle(PBTheme.amber)
                            .shadow(color: .black.opacity(0.45), radius: 2, y: 1)
                    }
                }
            }
            .mapStyle(.imagery(elevation: .realistic))
            .onTapGesture { location in
                if let coordinate = proxy.convert(location, from: .local) {
                    session.moveWaypoint(to: LatLon(lat: coordinate.latitude, lon: coordinate.longitude))
                }
            }
        }
        .onAppear { frameHole() }
        .onChange(of: session.round?.currentHole) { _, _ in frameHole() }
        .onChange(of: session.isTeePreview) { _, _ in frameHole() }
        .onChange(of: recenterToken) { _, _ in frameHole() }
        .ignoresSafeArea()
    }

    private func frameHole() {
        guard let hole = session.currentHole else { return }
        let origin = session.isTeePreview ? hole.tee : (session.playerCoordinate ?? hole.tee)
        let pin = hole.green.center
        let heading = GeoMath.bearingDegrees(from: origin, to: pin)
        let meters = max(GeoMath.haversineMeters(origin, pin) * 2.3, 260)
        let camera = MapCamera(
            centerCoordinate: GeoMath.midpoint(origin, pin).coordinate,
            distance: meters,
            heading: heading,
            pitch: 0
        )
        position = .camera(camera)
    }
}

private struct DistanceBubble: View {
    let value: Int
    var unit: DistanceUnit = .yards

    var body: some View {
        Text("\(value)")
            .font(.pbNumber(15, weight: .heavy))
            .foregroundStyle(PBTheme.ivory)
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(Color.black.opacity(0.78), in: Capsule())
            .overlay(Capsule().stroke(Color.white.opacity(0.16), lineWidth: 1))
            .accessibilityLabel("\(value) \(unit.abbreviation)")
    }
}

private struct TargetReticle: View {
    var body: some View {
        ZStack {
            Circle()
                .stroke(Color.white, lineWidth: 2)
                .frame(width: 28, height: 28)
            Circle()
                .fill(PBTheme.emerald)
                .frame(width: 10, height: 10)
            Rectangle()
                .fill(Color.white)
                .frame(width: 2, height: 34)
            Rectangle()
                .fill(Color.white)
                .frame(width: 34, height: 2)
        }
        .shadow(color: .black.opacity(0.4), radius: 3, y: 1)
        .frame(width: 44, height: 44)
        .contentShape(Rectangle())
    }
}

extension LatLon {
    var coordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: lat, longitude: lon)
    }
}
