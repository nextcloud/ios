// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2026 Marino Faggiana
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI
import MapKit

/// Map for the viewer's lower panel: one pin per photo, the current photo's pin selected.
/// The pins are the viewer's pages or, from the photo map, every photo of that map.
///
/// It wraps `MKMapView` rather than SwiftUI's `Map` because only `MKMapView` groups nearby pins into
/// clusters; without them, photos taken close together pile up into an unreadable stack.
struct NCImageAdaptiveMapView: UIViewRepresentable {
    let pins: [(ocId: String, coordinate: CLLocationCoordinate2D)]
    let currentOcId: String
    let pinColor: UIColor
    /// The size the map is laid out at: framing the pins needs it before the first layout pass.
    let size: CGSize
    /// Where the map opens and how close, as map points per screen point: unlike a visible rect or a camera,
    /// it gives the same zoom on a map of another size. Without it the map frames all the pins.
    var initialPosition: (center: MKMapPoint, scale: Double)?
    /// The photos of the pin the user tapped, and where the map was looking at that moment.
    let onSelect: (_ ocIds: [String], _ position: (center: MKMapPoint, scale: Double)) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeUIView(context: Context) -> MKMapView {
        let mapView = MKMapView(frame: CGRect(origin: .zero, size: size))
        mapView.delegate = context.coordinator
        mapView.register(MKMarkerAnnotationView.self, forAnnotationViewWithReuseIdentifier: MKMapViewDefaultAnnotationViewReuseIdentifier)
        mapView.register(MKMarkerAnnotationView.self, forAnnotationViewWithReuseIdentifier: MKMapViewDefaultClusterAnnotationViewReuseIdentifier)
        for pin in pins {
            let annotation = MKPointAnnotation()
            annotation.coordinate = pin.coordinate
            context.coordinator.annotations[pin.ocId] = annotation
            context.coordinator.ocIds[ObjectIdentifier(annotation)] = pin.ocId
        }
        mapView.addAnnotations(Array(context.coordinator.annotations.values))
        if let initialPosition {
            // Keep the zoom of the map the user came from, whatever the size of this one.
            // The current pin is not marked as shown: the first update brings it into view if it is out of it.
            let mapSize = MKMapSize(width: size.width * initialPosition.scale, height: size.height * initialPosition.scale)
            let origin = MKMapPoint(x: initialPosition.center.x - mapSize.width / 2, y: initialPosition.center.y - mapSize.height / 2)
            mapView.setVisibleMapRect(MKMapRect(origin: origin, size: mapSize), animated: false)
            return mapView
        }
        // Frame all the pins, but never closer than a few streets: photos taken at one spot have no extent.
        var rect = pins.reduce(MKMapRect.null) { $0.union(MKMapRect(origin: MKMapPoint($1.coordinate), size: MKMapSize())) }
        if !rect.isNull {
            let minimumSide = 500 * MKMapPointsPerMeterAtLatitude(MKMapPoint(x: rect.midX, y: rect.midY).coordinate.latitude)
            rect = rect.insetBy(dx: -max(0, minimumSide - rect.width) / 2, dy: -max(0, minimumSide - rect.height) / 2)
            // The selected pin is about 100 points tall and grows upwards: leave it room at the top.
            mapView.setVisibleMapRect(rect, edgePadding: UIEdgeInsets(top: 110, left: 30, bottom: 20, right: 30), animated: false)
        }
        // At opening every pin is in view: mark the current one as shown so that it does not move the map.
        context.coordinator.shownOcId = currentOcId
        return mapView
    }

    func updateUIView(_ mapView: MKMapView, context: Context) {
        context.coordinator.parent = self
        context.coordinator.showCurrent(in: mapView)
    }

    @MainActor
    final class Coordinator: NSObject, MKMapViewDelegate {
        var parent: NCImageAdaptiveMapView
        var annotations: [String: MKPointAnnotation] = [:]
        var ocIds: [ObjectIdentifier: String] = [:]
        var shownOcId: String?

        init(_ parent: NCImageAdaptiveMapView) {
            self.parent = parent
        }

        /// Selects the current photo's pin and brings it into view, keeping the zoom the user chose.
        func showCurrent(in mapView: MKMapView) {
            let ocId = parent.currentOcId
            guard shownOcId != ocId else { return }
            // Adding the pins again asks for their views again: only the current pin stays out of clusters.
            let changed = [shownOcId, ocId].compactMap { $0.flatMap { annotations[$0] } }
            shownOcId = ocId
            mapView.removeAnnotations(changed)
            mapView.addAnnotations(changed)
            guard let current = annotations[ocId] else { return }
            // A selected pin is tall: near an edge it would be cut off, so treat the border as out of view.
            let visible = mapView.visibleMapRect
            if !visible.insetBy(dx: visible.width * 0.15, dy: visible.height * 0.25).contains(MKMapPoint(current.coordinate)) {
                mapView.setCenter(current.coordinate, animated: true)
            }
        }

        private func position(of mapView: MKMapView) -> (center: MKMapPoint, scale: Double) {
            let visible = mapView.visibleMapRect
            return (center: MKMapPoint(x: visible.midX, y: visible.midY), scale: visible.width / max(1, mapView.bounds.width))
        }

        /// Selecting works only once the pin has a view on the map, which at opening is after the first layout.
        func mapView(_ mapView: MKMapView, didAdd views: [MKAnnotationView]) {
            guard let current = annotations[parent.currentOcId], views.contains(where: { $0.annotation === current }) else { return }
            mapView.selectAnnotation(current, animated: false)
        }

        func mapView(_ mapView: MKMapView, viewFor annotation: MKAnnotation) -> MKAnnotationView? {
            if annotation is MKClusterAnnotation {
                let view = mapView.dequeueReusableAnnotationView(withIdentifier: MKMapViewDefaultClusterAnnotationViewReuseIdentifier, for: annotation)
                if let marker = view as? MKMarkerAnnotationView {
                    marker.markerTintColor = parent.pinColor
                    // A group at the current photo's spot stays readable in front of its tall pin.
                    marker.zPriority = .max
                    // The bubble shows only how many photos it holds.
                    marker.titleVisibility = .hidden
                    marker.subtitleVisibility = .hidden
                }
                return view
            }
            guard let ocId = ocIds[ObjectIdentifier(annotation)] else { return nil }
            let view = mapView.dequeueReusableAnnotationView(withIdentifier: MKMapViewDefaultAnnotationViewReuseIdentifier, for: annotation)
            if let marker = view as? MKMarkerAnnotationView {
                let isCurrent = ocId == parent.currentOcId
                marker.clusteringIdentifier = isCurrent ? nil : "photo"
                marker.displayPriority = isCurrent ? .required : .defaultHigh
                // The current pin stands in nobody's way: otherwise the map hides the group of photos beneath it.
                marker.collisionMode = isCurrent ? .none : .rectangle
                marker.glyphImage = UIImage(systemName: "photo")
                marker.markerTintColor = parent.pinColor
            }
            return view
        }

        func mapView(_ mapView: MKMapView, didSelect annotation: MKAnnotation) {
            if let cluster = annotation as? MKClusterAnnotation {
                mapView.deselectAnnotation(cluster, animated: false)
                let members = cluster.memberAnnotations
                let span = members.reduce(MKMapRect.null) { $0.union(MKMapRect(origin: MKMapPoint($1.coordinate), size: MKMapSize())) }
                let diagonal = MKMapPoint(x: span.minX, y: span.minY).distance(to: MKMapPoint(x: span.maxX, y: span.maxY))
                if diagonal < 50 || mapView.visibleMapRect.width < span.width * 4 {
                    // Taken at the same spot: zooming in would never split them, so show them.
                    let ocIds = members.compactMap { self.ocIds[ObjectIdentifier($0)] }
                    if !ocIds.isEmpty {
                        parent.onSelect(ocIds, position(of: mapView))
                    }
                } else {
                    mapView.showAnnotations(members, animated: true)
                }
            } else if let ocId = ocIds[ObjectIdentifier(annotation)], ocId != parent.currentOcId {
                parent.onSelect([ocId], position(of: mapView))
            }
        }
    }
}
