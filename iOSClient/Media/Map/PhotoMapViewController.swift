// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2026 Marino Faggiana
// SPDX-License-Identifier: GPL-3.0-or-later

import UIKit
import MapKit
import SwiftUI
import NextcloudKit

/// Shows the geotagged photos of the Media timeline on a map, as the Map view of Nextcloud Photos on the web.
///
/// It uses `MKMapView` rather than SwiftUI's `Map` because only `MKMapView` groups nearby pins into
/// clusters, which keeps a library with thousands of geotagged photos readable.
final class PhotoMapViewController: UIViewController, MKMapViewDelegate, UIGestureRecognizerDelegate {
    /// How many of the latest photos the map asks the server for when it opens, as the web map does.
    private static let latestPhotosCount = 500
    /// The smallest area the map frames, so a few photos taken close together don't open on a single street.
    private static let minimumFramedDistance: CLLocationDistance = 20_000

    private weak var controller: NCMainTabBarController?
    private let mapView = MKMapView()
    private lazy var mapLeadingConstraint = mapView.leadingAnchor.constraint(equalTo: view.leadingAnchor)
    private var annotations: [PhotoMapAnnotation] = []
    private var hasFramedPhotos = false
    private var hasFetchedLatestPhotos = false
    /// Once the user pans, zooms or taps a group, the map stays where they put it.
    private var userMovedMap = false
    /// A tapped photo whose preview is still downloading: further taps wait for it.
    private var isDownloadingPreview = false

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
        for recognizer in [UIPanGestureRecognizer(), UIPinchGestureRecognizer()] {
            recognizer.addTarget(self, action: #selector(userGesture(_:)))
            recognizer.delegate = self
            recognizer.cancelsTouchesInView = false
            mapView.addGestureRecognizer(recognizer)
        }
        NSLayoutConstraint.activate([
            mapView.topAnchor.constraint(equalTo: view.topAnchor),
            mapView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            mapLeadingConstraint,
            mapView.trailingAnchor.constraint(equalTo: view.trailingAnchor)
        ])
    }

    override func viewSafeAreaInsetsDidChange() {
        super.viewSafeAreaInsetsDidChange()
        // The map runs edge to edge, but not beneath the sidebar column kept beside the content.
        mapLeadingConstraint.constant = (tabBarController?.additionalSafeAreaInsets.left ?? 0)
            + (navigationController?.additionalSafeAreaInsets.left ?? 0)
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        Task {
            await loadPhotos()
            await fetchLatestPhotos()
        }
    }

    @objc private func userGesture(_ recognizer: UIGestureRecognizer) {
        if recognizer.state == .began {
            userMovedMap = true
        }
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        true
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

        // Also when nothing changed: the first load of a library without geotagged photos finds no photos twice.
        defer { updateEmptyState() }
        guard newAnnotations.map(\.metadata.ocId) != annotations.map(\.metadata.ocId) else { return }
        mapView.removeAnnotations(annotations)
        annotations = newAnnotations
        mapView.addAnnotations(annotations)

        // Frame the photos as they come in, until the user moves the map.
        if !userMovedMap, !annotations.isEmpty {
            framePhotos(animated: hasFramedPhotos)
            hasFramedPhotos = true
        }
    }

    /// The device only knows the photos Media has already loaded, which can be just a few screens
    /// on a new account. Like the web map, ask the server for the latest photos once per opening.
    private func fetchLatestPhotos() async {
        guard !hasFetchedLatestPhotos, let controller else { return }
        hasFetchedLatestPhotos = true
        let account = controller.account
        guard let tableAccount = await NCManageDatabase.shared.getTableAccountAsync(predicate: NSPredicate(format: "account == %@", account)) else { return }

        var files: [NKFile] = []
        let ticket = NCManageDatabase.listingTicket()
        await NCMediaNetwork().searchMediaPage(
            path: tableAccount.mediaPath,
            firstDate: .distantFuture,
            lastDate: .distantPast,
            account: account,
            dateSort: .modified,
            paginate: false,
            limit: Self.latestPhotosCount,
            // Media, still under the map, cancels its own searches when the map covers it.
            taskDescription: NCGlobal.shared.taskDescriptionMediaMapSearch) { newFiles in
            files.append(contentsOf: newFiles)
        }

        guard !files.isEmpty, self.controller?.account == account else { return }
        _ = await NCManageDatabase.shared.syncPlaceholderMetadatasAsync(files: files, metadatas: [], ticket: ticket)
        await loadPhotos()
    }

    /// The coordinates in the area with the most photos, so a few far-away photos (a trip abroad)
    /// don't make the map open on a whole continent. The map is split into cells of 1 degree
    /// (about 100 km); the area is the busiest cell and the eight cells around it. The other photos
    /// stay on the map and show up when zooming out. Pass the coordinates newest first.
    static func densestArea(of coordinates: [CLLocationCoordinate2D]) -> [CLLocationCoordinate2D] {
        struct Cell: Hashable { let latitude: Int; let longitude: Int }
        func cell(_ coordinate: CLLocationCoordinate2D) -> Cell {
            Cell(latitude: Int(coordinate.latitude.rounded(.down)), longitude: Int(coordinate.longitude.rounded(.down)))
        }

        // On a tie the cell seen first wins: the map passes the newest photos first.
        var counts: [Cell: Int] = [:]
        var busiest: Cell?
        for coordinate in coordinates {
            let key = cell(coordinate)
            counts[key, default: 0] += 1
            if let current = busiest, counts[current, default: 0] >= counts[key, default: 0] { continue }
            busiest = key
        }
        guard let busiest else { return coordinates }
        return coordinates.filter {
            let other = cell($0)
            return abs(other.latitude - busiest.latitude) <= 1 && abs(other.longitude - busiest.longitude) <= 1
        }
    }

    private func framePhotos(animated: Bool) {
        let framed = Self.densestArea(of: annotations.map(\.coordinate))
        var rect = framed.reduce(MKMapRect.null) { $0.union(MKMapRect(origin: MKMapPoint($1), size: MKMapSize())) }
        let center = MKMapPoint(x: rect.midX, y: rect.midY).coordinate
        let minimumSide = Self.minimumFramedDistance * MKMapPointsPerMeterAtLatitude(center.latitude)
        rect = rect.insetBy(dx: -max(0, minimumSide - rect.width) / 2, dy: -max(0, minimumSide - rect.height) / 2)
        mapView.setVisibleMapRect(rect, edgePadding: UIEdgeInsets(top: 60, left: 40, bottom: 60, right: 40), animated: animated)
    }

    private func updateEmptyState() {
        guard annotations.isEmpty else {
            contentUnavailableConfiguration = nil
            return
        }
        var configuration = UIContentUnavailableConfiguration.emptyState(systemImage: "map",
                                                                         title: NSLocalizedString("_photo_map_empty_", comment: ""),
                                                                         description: NSLocalizedString("_photo_map_empty_desc_", comment: ""),
                                                                         account: controller?.account)
        var background = UIBackgroundConfiguration.clear()
        background.backgroundColor = .systemBackground.withAlphaComponent(0.85)
        configuration.background = background
        contentUnavailableConfiguration = configuration
    }

    // MARK: - Navigation

    /// Where the map looks and how close, as map points per screen point: the viewer's map, of another size,
    /// opens from it at the same zoom.
    private var mapPosition: (center: MKMapPoint, scale: Double) {
        let visible = mapView.visibleMapRect
        return (center: MKMapPoint(x: visible.midX, y: visible.midY), scale: visible.width / max(1, mapView.bounds.width))
    }

    /// Opens the photos of one pin. The viewer's own map keeps every photo of this map, starting from
    /// `position`, so that the user reaches another pin from there: its photos then replace the viewer's.
    /// A photo with no saved preview gets one first: the viewer then zooms out of the pin and shows the
    /// photo at once, instead of fading in to an empty page while it downloads the preview itself.
    private func openViewer(at annotation: PhotoMapAnnotation, among photos: [PhotoMapAnnotation], position: (center: MKMapPoint, scale: Double)) {
        guard !isDownloadingPreview else { return }
        let metadata = annotation.metadata
        guard savedPreview(of: metadata) == nil else {
            presentViewer(at: annotation, among: photos, position: position)
            return
        }
        isDownloadingPreview = true
        Task { @MainActor [weak self] in
            let result = await NextcloudKit.shared.downloadPreviewAsync(fileId: metadata.fileId, etag: metadata.etag, account: metadata.account)
            if result.error == .success, let data = result.responseData?.data {
                NCUtility().createImageFileFrom(data: data, metadata: metadata)
            }
            guard let self else { return }
            self.isDownloadingPreview = false
            self.presentViewer(at: annotation, among: photos, position: position)
        }
    }

    private func presentViewer(at annotation: PhotoMapAnnotation, among photos: [PhotoMapAnnotation], position: (center: MKMapPoint, scale: Double)) {
        guard let controller else { return }
        let model = NCMediaViewerModel(
            currentMetadata: annotation.metadata,
            ocIds: photos.map(\.metadata.ocId),
            account: controller.account,
            loader: NCMediaViewerLoader()
        )
        NCMediaViewerPresenter.shared.show(
            model: model,
            viewerTransitionSource: viewerTransitionSource(for: annotation.metadata.ocId),
            from: controller.view,
            contextMenuController: controller,
            mapPins: annotations.map { (ocId: $0.metadata.ocId, coordinate: $0.coordinate) },
            mapInitialPosition: position,
            onSelectOtherMapPins: { [weak self] ocIds, position in
                // The viewer asks from its own map: replace it once that call has returned.
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    let members = Set(ocIds)
                    let photos = self.annotations.filter { members.contains($0.metadata.ocId) }
                    guard let first = photos.first else { return }
                    // Follow the viewer's map, so that closing the viewer shows the place the user moved to.
                    self.userMovedMap = true
                    let size = MKMapSize(width: self.mapView.bounds.width * position.scale, height: self.mapView.bounds.height * position.scale)
                    let origin = MKMapPoint(x: position.center.x - size.width / 2, y: position.center.y - size.height / 2)
                    self.mapView.setVisibleMapRect(MKMapRect(origin: origin, size: size), animated: false)
                    self.openViewer(at: first, among: photos, position: position)
                }
            },
            closingTransitionSourceProvider: { [weak self] ocId in
                self?.viewerTransitionSource(for: ocId)
            }
        )
    }

    /// The pin of a photo, or the group holding it, for the viewer to zoom out of and back into, as from
    /// a cell in Media. nil when the pin is off the map or its photo has no saved preview: the viewer then fades.
    private func viewerTransitionSource(for ocId: String) -> NCMediaViewerTransitionSource? {
        guard let annotation = annotations.first(where: { $0.metadata.ocId == ocId }),
              let window = mapView.window else {
            return nil
        }
        // A photo inside a group keeps a hidden pin of its own: the group's pin is the one on screen.
        var pin = mapView.view(for: annotation)
        if pin?.isHidden ?? true {
            pin = mapView.annotations.lazy
                .compactMap { $0 as? MKClusterAnnotation }
                .first { $0.memberAnnotations.contains { $0 === annotation } }
                .flatMap { mapView.view(for: $0) }
        }
        guard let pin, !pin.isHidden, mapView.bounds.intersects(pin.convert(pin.bounds, to: mapView)),
              let image = savedPreview(of: annotation.metadata) else {
            return nil
        }

        // A circle on the marker's balloon, which grows into the photo.
        let side = min(pin.bounds.width, pin.bounds.height)
        let balloon = CGRect(x: pin.bounds.midX - side / 2, y: pin.bounds.minY, width: side, height: side)
        return NCMediaViewerTransitionSource(image: image, sourceFrame: pin.convert(balloon, to: window), cornerRadius: side / 2)
    }

    private func savedPreview(of metadata: tableMetadata) -> UIImage? {
        let utility = NCUtility()
        let global = NCGlobal.shared
        return [global.previewExt1024, global.previewExt512, global.previewExt256].lazy
            .compactMap { utility.getImage(ocId: metadata.ocId, etag: metadata.etag, ext: $0, userId: metadata.userId, urlBase: metadata.urlBase) }
            .first
    }

    // MARK: - MKMapViewDelegate

    func mapView(_ mapView: MKMapView, viewFor annotation: MKAnnotation) -> MKAnnotationView? {
        let tintColor = NCBrandColor.shared.getElement(account: controller?.account)
        if annotation is MKClusterAnnotation {
            let view = mapView.dequeueReusableAnnotationView(withIdentifier: MKMapViewDefaultClusterAnnotationViewReuseIdentifier, for: annotation)
            if let marker = view as? MKMarkerAnnotationView {
                marker.markerTintColor = tintColor
                // The bubble shows only how many photos it holds, not the first photo's file name.
                marker.titleVisibility = .hidden
                marker.subtitleVisibility = .hidden
            }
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
                openViewer(at: first, among: photos, position: mapPosition)
            } else {
                // Zoom in on the group; it splits into single photos once they no longer overlap.
                userMovedMap = true
                mapView.showAnnotations(cluster.memberAnnotations, animated: true)
            }
        } else if let photo = annotation as? PhotoMapAnnotation {
            // A single pin is a single photo: the viewer pages only through it, not every photo on the map.
            openViewer(at: photo, among: [photo], position: mapPosition)
        }
    }
}
