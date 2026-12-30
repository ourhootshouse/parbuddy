import MapKit
import SwiftUI

struct HoleMapView: View {
    @ObservedObject var session: RoundSession
    var recenterToken: Int
    @State private var position: MapCameraPosition = .automatic

    var body: some View {
        MapReader { proxy in
            Map(position: $position, interactionModes: [.pan, .zoom, .rotate]) {
                if let hole = session.currentHole, let player = session.playerCoordinate {
                    let pin = hole.green.center.coordinate
                    let playerCoord = player.coordinate
                    if let waypoint = session.waypoint {
                        let way = waypoint.coordinate
                        MapPolyline(coordinates: [playerCoord, way])
                            .stroke(.white, lineWidth: 3)
                        MapPolyline(coordinates: [way, pin])
                            .stroke(.white, lineWidth: 3)
                        if let split = session.targetSplit {
                            Annotation("Carry", coordinate: GeoMath.midpoint(player, waypoint).coordinate) {
                                DistanceBubble(value: split.playerToWaypoint)
                            }
                            Annotation("Approach", coordinate: GeoMath.midpoint(waypoint, hole.green.center).coordinate) {
                                DistanceBubble(value: split.waypointToPin)
                            }
                        }
                        Annotation("Target", coordinate: way) {
                            Circle()
                                .fill(.white)
                                .frame(width: 22, height: 22)
                                .overlay(Circle().stroke(Color.black.opacity(0.35), lineWidth: 1))
                                .shadow(radius: 2)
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
                            .fill(Color.red)
                            .frame(width: 16, height: 16)
                            .overlay(Circle().stroke(.white, lineWidth: 2))
                    }
                    Annotation("Pin", coordinate: pin) {
                        Image(systemName: "flag.fill")
                            .font(.system(size: 18, weight: .bold))
                            .foregroundStyle(.yellow)
                            .shadow(radius: 2)
                    }
                }
            }
            .mapStyle(.imagery(elevation: .flat))
            .onTapGesture { location in
                if let coordinate = proxy.convert(location, from: .local) {
                    session.moveWaypoint(to: LatLon(lat: coordinate.latitude, lon: coordinate.longitude))
                }
            }
        }
        .onAppear { frameHole() }
        .onChange(of: session.round?.currentHole) { _, _ in frameHole() }
        .onChange(of: recenterToken) { _, _ in frameHole() }
        .ignoresSafeArea()
    }

    private func frameHole() {
        guard let hole = session.currentHole, let player = session.playerCoordinate else { return }
        let pin = hole.green.center
        let heading = GeoMath.bearingDegrees(from: player, to: pin)
        let meters = max(GeoMath.haversineMeters(player, pin) * 2.3, 260)
        let camera = MapCamera(
            centerCoordinate: GeoMath.midpoint(player, pin).coordinate,
            distance: meters,
            heading: heading,
            pitch: 0
        )
        position = .camera(camera)
    }
}

private struct DistanceBubble: View {
    let value: Int
    var body: some View {
        Text("\(value)")
            .font(.pbNumber(16, weight: .heavy))
            .foregroundStyle(.white)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(Color.black.opacity(0.72), in: Capsule())
    }
}

extension LatLon {
    var coordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: lat, longitude: lon)
    }
}
