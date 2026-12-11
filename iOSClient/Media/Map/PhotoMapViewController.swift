// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2026 Marino Faggiana
// SPDX-License-Identifier: GPL-3.0-or-later

import UIKit
import MapKit
import SwiftUI

/// Shows the geotagged photos of the Media timeline on a map, as the Map view of Nextcloud Photos on the web.
///
/// It uses `MKMapView` rather than SwiftUI's `Map` because only `MKMapView` groups nearby pins into
/// clusters, which keeps a library with thousands of geotagged photos readable.
final class PhotoMapViewController: UIViewController, MKMapViewDelegate {
    private weak var controller: NCMainTabBarController?
    private let mapView = MKMapView()
    private var annotations: [PhotoMapAnnotation] = []
    private var hasFramedPhotos = false

    init(controller: NCMainTabBarController) {
        self.controller = controller
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = NSLocalizedString("_photo_map_", comment: "")
        navigationItem.largeTitleDisplayMode = .never

        mapView.delegate = self
        mapView.register(MKMarkerAnnotationView.self, forAnnotationViewWithReuseIdentifier: MKMapViewDefaultAnnotationViewReuseIdentifier)
        mapView.register(MKMarkerAnnotationView.self, forAnnotationViewWithReuseIdentifier: MKMapViewDefaultClusterAnnotationViewReuseIdentifier)
        mapView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(mapView)
        NSLayoutConstraint.activate([
            mapView.topAnchor.constraint(equalTo: view.topAnchor),
            mapView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            mapView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            mapView.trailingAnchor.constraint(equalTo: view.trailingAnchor)
        ])

        navigationItem.rightBarButtonItem = UIBarButtonItem(
            title: NSLocalizedString("_places_", comment: ""),
            image: UIImage(systemName: "list.bullet"),
            primaryAction: UIAction { [weak self] _ in self?.showPlaces() }
        )
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        Task { await loadPhotos() }
    }

    // MARK: - Data

    private func loadPhotos() async {
        guard let controller else { return }
        let session = NCSession.shared.getSession(controller: controller)
        let database = NCManageDatabase.shared
        guard let account = await database.getTableAccountAsync(predicate: NSPredicate(format: "account == %@", session.account)) else { return }

        let mediaPredicate = NCMedia.getMediaPredicate(session: session, mediaPath: account.mediaPath, filter: .all)
        // Photos without GPS metadata sometimes carry a null island position.
        let locationPredicate = NSPredicate(format: "latitude != 0 OR longitude != 0")
        let metadatas = await database.getMetadatasAsync(
            predicate: NSCompoundPredicate(andPredicateWithSubpredicates: [mediaPredicate, locationPredicate])
        )
        let newAnnotations = metadatas
            .filter { CLLocationCoordinate2DIsValid(CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude)) }
            .sorted { $0.date as Date > $1.date as Date }
            .map { PhotoMapAnnotation(metadata: $0) }

        guard newAnnotations.map(\.metadata.ocId) != annotations.map(\.metadata.ocId) else { return }
        mapView.removeAnnotations(annotations)
        annotations = newAnnotations
        mapView.addAnnotations(annotations)
        updateEmptyState()

        // Frame the photos once, then leave the map where the user moves it.
        if !hasFramedPhotos, !annotations.isEmpty {
            hasFramedPhotos = true
            mapView.showAnnotations(annotations, animated: false)
        }
    }

    private func updateEmptyState() {
        guard annotations.isEmpty else {
            contentUnavailableConfiguration = nil
            return
        }
        var configuration = UIContentUnavailableConfiguration.empty()
        configuration.image = UIImage(systemName: "map")
        configuration.text = NSLocalizedString("_photo_map_empty_", comment: "")
        configuration.secondaryText = NSLocalizedString("_photo_map_empty_desc_", comment: "")
        var background = UIBackgroundConfiguration.clear()
        background.backgroundColor = .systemBackground.withAlphaComponent(0.85)
        configuration.background = background
        contentUnavailableConfiguration = configuration
    }

    // MARK: - Navigation

    private func showPlaces() {
        guard let controller else { return }
        let account = controller.account
        let screen = PlacesScreen(account: account) { [weak self, weak controller] place in
            guard let self, let controller, place.account == controller.account else { return }
            let detailController = AlbumsViewController()
            detailController.initialAlbum = place
            self.navigationController?.pushViewController(detailController, animated: true)
        }
        let hostingController = UIHostingController(rootView: screen.environment(\.localAccount, account))
        hostingController.title = NSLocalizedString("_places_", comment: "")
        hostingController.navigationItem.largeTitleDisplayMode = .never
        hostingController.view.tintColor = NCBrandColor.shared.getElement(account: account)
        navigationController?.pushViewController(hostingController, animated: true)
    }

    private func openViewer(at annotation: PhotoMapAnnotation, among photos: [PhotoMapAnnotation]) {
        guard let controller else { return }
        let model = NCMediaViewerModel(
            currentMetadata: annotation.metadata,
            ocIds: photos.map(\.metadata.ocId),
            account: controller.account,
            loader: NCMediaViewerLoader()
        )
        NCMediaViewerPresenter.shared.show(
            model: model,
            viewerTransitionSource: nil,
            from: controller.view,
            contextMenuController: controller
        )
    }

    // MARK: - MKMapViewDelegate

    func mapView(_ mapView: MKMapView, viewFor annotation: MKAnnotation) -> MKAnnotationView? {
        let tintColor = NCBrandColor.shared.getElement(account: controller?.account)
        if annotation is MKClusterAnnotation {
            let view = mapView.dequeueReusableAnnotationView(withIdentifier: MKMapViewDefaultClusterAnnotationViewReuseIdentifier, for: annotation)
            (view as? MKMarkerAnnotationView)?.markerTintColor = tintColor
            return view
        }
        guard annotation is PhotoMapAnnotation else { return nil }
        let view = mapView.dequeueReusableAnnotationView(withIdentifier: MKMapViewDefaultAnnotationViewReuseIdentifier, for: annotation)
        if let marker = view as? MKMarkerAnnotationView {
            marker.clusteringIdentifier = "photo"
            marker.glyphImage = UIImage(systemName: "photo")
            marker.markerTintColor = tintColor
            marker.titleVisibility = .hidden
        }
        return view
    }

    func mapView(_ mapView: MKMapView, didSelect annotation: MKAnnotation) {
        mapView.deselectAnnotation(annotation, animated: false)
        if let cluster = annotation as? MKClusterAnnotation {
            let members = Set(cluster.memberAnnotations.compactMap { ($0 as? PhotoMapAnnotation)?.metadata.ocId })
            let photos = annotations.filter { members.contains($0.metadata.ocId) }
            guard let first = photos.first else { return }
            let span = photos.reduce(MKMapRect.null) { $0.union(MKMapRect(origin: MKMapPoint($1.coordinate), size: MKMapSize())) }
            let diagonal = MKMapPoint(x: span.minX, y: span.minY).distance(to: MKMapPoint(x: span.maxX, y: span.maxY))
            if diagonal < 50 || mapView.visibleMapRect.width < span.width * 4 {
                // Taken at the same spot: zooming in would never split them, so show them.
                openViewer(at: first, among: photos)
            } else {
                // Zoom in on the group; it splits into single photos once they no longer overlap.
                mapView.showAnnotations(cluster.memberAnnotations, animated: true)
            }
        } else if let photo = annotation as? PhotoMapAnnotation {
            openViewer(at: photo, among: annotations)
        }
    }
}
