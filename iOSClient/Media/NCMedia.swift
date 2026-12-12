// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2019 Marino Faggiana
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import UIKit
import NextcloudKit
import RealmSwift

class NCMedia: UIViewController {
    @IBOutlet weak var collectionView: UICollectionView!

    let layout = NCMediaLayout()
    let gradientLayer = CAGradientLayer()
    var layoutType = NCGlobal.shared.mediaLayoutRatio
    var documentPickerViewController: NCDocumentPickerViewController?
    var tabBarSelect: NCMediaSelectTabBar!
    let utilityFileSystem = NCUtilityFileSystem()
    let global = NCGlobal.shared
    let utility = NCUtility()
    let database = NCManageDatabase.shared
    let imageCache = NCImageCache.shared
    let networking = NCNetworking.shared
    var dataSource = NCMediaDataSource()
    var isEditMode = false
    var fileSelect: [String] = []
    var attributesZoomIn: UIMenuElement.Attributes = []
    var attributesZoomOut: UIMenuElement.Attributes = []
    var filter: NCMediaFilter = .all
    private var preferredDateSort: NCMediaNetwork.DateSort = .captured
    var supportsCaptureDateSort: Bool {
        guard let capabilities = networking.capabilities[session.account] else {
            return false
        }
        return NCBrandOptions.shared.isServerVersion(capabilities, greaterOrEqualTo: .v33)
    }
    var dateSort: NCMediaNetwork.DateSort {
        supportsCaptureDateSort ? preferredDateSort : .modified
    }
    var timeIntervalSearchNewMedia: TimeInterval = 2.0
    var timerSearchNewMedia: Timer?
    let livePhotoImage = NCUtility().loadImage(named: "livephoto", colors: [.white])
    let playImage = NCUtility().loadImage(named: "play.fill", colors: [.white])
    var photoImage = UIImage()
    var videoImage = UIImage()
    var pinchGesture: UIPinchGestureRecognizer = UIPinchGestureRecognizer()

    /// Media pinches through the same column counts on every device, up to 8: on a phone the last
    /// step is the densest overview. Only a narrow window (iPad or Mac) stops earlier.
    var maxColumns: Int {
        max(1, Int(collectionView.bounds.width / 40))
    }
    let columnsPinchTransition = NCColumnsPinchTransition()
    var numberOfColumns: Int = 0
    var imageLoadingTasks: [String: Task<Void, Never>] = [:]
    let debouncerLoadDataSource = NCDebouncer(delay: .seconds(3), maxEventCount: 10)
    let debouncerSearch = NCDebouncer(delay: .seconds(2), maxEventCount: 10)

    var searchMediaTask: Task<Void, Never>?
    var buildDataSourceTask: Task<Void, Never>?

    var datasourceMediaInProgress: Bool = false {
        didSet {
            // Same as below: an empty timeline must not keep "Search in progress" once loading ends.
            if oldValue, !datasourceMediaInProgress, dataSource.isEmpty() {
                collectionViewReloadData()
            }
        }
    }
    /// A search was asked for while another was running.
    var searchMediaPending = false
    var searchMediaInProgress: Bool = false {
        didSet {
            guard oldValue != searchMediaInProgress else {
                return
            }

            updateLeftBarButtonItems(activity: searchMediaInProgress)
            // An empty timeline shows "Search in progress" or the empty message:
            // redraw it, or a search that finds nothing leaves "in progress" on screen.
            if dataSource.isEmpty() {
                collectionViewReloadData()
            }
        }
    }

    internal lazy var buttonDateBarItem: UIBarButtonItem = {
        let action = UIAction(title: NSLocalizedString("_select_date_", comment: ""), image: UIImage(systemName: "calendar")) { [weak self] _ in
            self?.presentMediaDatePicker()
        }
        let item = UIBarButtonItem(image: UIImage(systemName: "calendar"), primaryAction: action)
        item.menuRepresentation = action
        item.accessibilityLabel = action.title
        if #available(iOS 27.1, *) {
            item.axisBehavior = .horizontalOnly
        }
        return item
    }()
    internal lazy var buttonMapBarItem: UIBarButtonItem = {
        let action = UIAction(title: NSLocalizedString("_photo_map_", comment: ""), image: UIImage(systemName: "map")) { [weak self] _ in
            guard let self, let controller = self.controller else { return }
            self.navigationController?.pushViewController(PhotoMapViewController(controller: controller), animated: true)
        }
        let item = UIBarButtonItem(image: UIImage(systemName: "map"), primaryAction: action)
        item.menuRepresentation = action
        item.accessibilityLabel = action.title
        if #available(iOS 27.1, *) {
            item.axisBehavior = .horizontalOnly
        }
        return item
    }()
    internal var lastVisibleDateRange: (first: IndexPath, last: IndexPath)?

    internal lazy var searchActivityIndicator: UIActivityIndicatorView = {
        let activityIndicator = UIActivityIndicatorView(style: .medium)
        activityIndicator.hidesWhenStopped = true
        return activityIndicator
    }()

    internal lazy var searchActivityBarButtonItem: UIBarButtonItem = {
        UIBarButtonItem(customView: searchActivityIndicator)
    }()

    @MainActor
    var session: NCSession.Session {
        NCSession.shared.getSession(controller: tabBarController)
    }

    @MainActor
    var controller: NCMainTabBarController? {
        self.tabBarController as? NCMainTabBarController
    }

    var isViewActived: Bool {
        return self.isViewLoaded && self.view.window != nil
    }

    // Album selection presents Media in a sheet and keeps searching while selecting.
    var allowsSearchWhileSelecting: Bool { false }

    var isMediaPresentationActive: Bool {
        isViewActived && tabBarController?.selectedViewController === navigationController
    }

    var isPinchGestureActive: Bool {
        return pinchGesture.state == .began || pinchGesture.state == .changed
    }

    @MainActor
    var sceneIdentifier: String {
        (self.tabBarController as? NCMainTabBarController)?.sceneIdentifier ?? ""
    }

    @MainActor
    internal var windowScene: UIWindowScene? {
       SceneManager.shared.getWindowScene(controller: self.tabBarController as? NCMainTabBarController)
    }

    // MARK: - View Life Cycle

    override func viewDidLoad() {
        super.viewDidLoad()

        view.backgroundColor = .systemBackground

        collectionView.register(UINib(nibName: "NCSectionFirstHeaderEmptyData", bundle: nil), forSupplementaryViewOfKind: mediaSectionHeader, withReuseIdentifier: "sectionFirstHeaderEmptyData")
        collectionView.register(UINib(nibName: "NCMediaSectionHeader", bundle: nil), forSupplementaryViewOfKind: mediaSectionHeader, withReuseIdentifier: "sectionHeader")
        collectionView.register(UINib(nibName: "NCSectionFooter", bundle: nil), forSupplementaryViewOfKind: mediaSectionFooter, withReuseIdentifier: "sectionFooter")
        collectionView.register(UINib(nibName: "NCMediaCell", bundle: nil), forCellWithReuseIdentifier: "mediaCell")
        collectionView.alwaysBounceVertical = true
        collectionView.contentInset = UIEdgeInsets(top: 0, left: 0, bottom: 0, right: 0)
        collectionView.backgroundColor = .systemBackground
        collectionView.dragInteractionEnabled = true
        collectionView.dragDelegate = self
        collectionView.dropDelegate = self
        collectionView.accessibilityIdentifier = "NCMedia"

        layout.overlaysSectionHeader = true
        collectionView.collectionViewLayout = layout
        let mediaLayout = database.getLayoutForView(account: session.account, key: global.layoutViewMedia, serverUrl: "", layoutType: global.mediaLayoutRatio)
        layoutType = mediaLayout.layout
        preferredDateSort = NCMediaNetwork.DateSort(rawValue: mediaLayout.sort) ?? .captured

        // Gradient Layer
        gradientLayer.startPoint = CGPoint(x: 0, y: 0)
        gradientLayer.endPoint   = CGPoint(x: 0, y: 1)

        gradientLayer.colors = [
            UIColor.black.withAlphaComponent(0.55).cgColor,
            UIColor.black.withAlphaComponent(0.40).cgColor,
            UIColor.black.withAlphaComponent(0.25).cgColor,
            UIColor.black.withAlphaComponent(0.15).cgColor,
            UIColor.black.withAlphaComponent(0.08).cgColor,
            UIColor.black.withAlphaComponent(0.04).cgColor,
            UIColor.black.withAlphaComponent(0.015).cgColor,
            UIColor.clear.cgColor
        ]

        navigationItem.leftItemsSupplementBackButton = true
        navigationItem.leftBarButtonItem = nil

        pinchGesture = UIPinchGestureRecognizer(target: self, action: #selector(handlePinchGesture(_:)))
        collectionView.addGestureRecognizer(pinchGesture)

        Task {
            await loadDataSource()
        }

        NotificationCenter.default.addObserver(forName: NSNotification.Name(rawValue: global.notificationCenterChangeUser), object: nil, queue: nil) { [weak self] notification in
            guard let self else {
                return
            }
            Task { @MainActor in
                guard let userInfo = notification.userInfo,
                   let account = userInfo["account"] as? String else {
                    return
                }

                // The map, the places and a place's photos belong to the previous account.
                let sourceController = userInfo["controller"] as? NCMainTabBarController
                if sourceController == nil || sourceController === self.controller {
                    self.navigationController?.popToRootViewController(animated: false)
                }

                let mediaLayout = self.database.getLayoutForView(account: account, key: self.global.layoutViewMedia, serverUrl: "")
                self.layoutType = mediaLayout.layout
                self.preferredDateSort = NCMediaNetwork.DateSort(rawValue: mediaLayout.sort) ?? .captured
                // Columns are saved per account: read the new account's.
                self.numberOfColumns = 0
                self.buildMediaPhotoVideo(columnCount: self.getColumnCount())
                self.collectionView.collectionViewLayout.invalidateLayout()

                // Stop the previous account's searches.
                await self.networkRemoveAll()

                // Leave selection mode: the selected photos belong to the previous account.
                if self.isEditMode {
                    self.setEditMode(false)
                }
                // The filter is a temporary view, not a setting: the new account starts on the whole timeline.
                self.filter = .all
                await (self.navigationController as? NCMediaNavigationController)?.updateNavigationMenu()

                self.imageCache.removeAll()
                self.dataSource.clearCompactMetadatas()
                self.setTitleDate()

                await self.loadDataSource(forced: true)
                await self.searchMediaUI(true)
            }
        }

        NotificationCenter.default.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: nil) { [weak self] _ in
            guard let self else {
                return
            }

            Task {
                await self.networkRemoveAll()
            }
        }
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)

        if tabBarSelect == nil {
            tabBarSelect = NCMediaSelectTabBar(
                controller: self.tabBarController,
                viewController: self,
                delegate: self
            )
        }

        Task { [weak self] in
            guard let self else {
                return
            }

            await (self.navigationController as? NCMediaNavigationController)?
                .setNavigationRightItems()

            if #unavailable(iOS 26.0) {
                (self.navigationController as? NCMediaNavigationController)?
                    .updateRightBarButtonsTint(to: .white)
            }
        }

        Task { [weak self] in
            guard let self else {
                return
            }

            await self.networking.transferDispatcher.addDelegate(self)

            guard !Task.isCancelled else {
                return
            }

            self.searchNewMedia()

            guard !Task.isCancelled else {
                return
            }

            self.collectionView.layoutIfNeeded()
            self.updateImageCacheWindow()
            self.setTitleDate()
        }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)

        NotificationCenter.default.addObserver(self, selector: #selector(enterForeground(_:)), name: UIApplication.willEnterForegroundNotification, object: nil)

        Task { [weak self] in
            await self?.loadDataSource()
        }
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)

        searchMediaTask?.cancel()
        searchMediaTask = nil

        buildDataSourceTask?.cancel()
        buildDataSourceTask = nil

        imageCache.removeAll()

        Task { [weak self] in
            guard let self else {
                return
            }

            await self.debouncerSearch.cancel()
            await self.debouncerLoadDataSource.cancel()

            await self.networking.transferDispatcher.removeDelegate(self)
            await self.networkRemoveAll()
        }

        NotificationCenter.default.removeObserver(
            self,
            name: UIApplication.willEnterForegroundNotification,
            object: nil
        )
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()

        setTitleDate()
    }

    // MARK: - Timer search media

    func setDateSort(_ dateSort: NCMediaNetwork.DateSort) async {
        guard supportsCaptureDateSort, self.dateSort != dateSort else { return }

        let account = session.account
        preferredDateSort = dateSort
        database.setLayoutForView(account: account, key: global.layoutViewMedia, serverUrl: "", sort: dateSort.rawValue)
        buildDataSourceTask?.cancel()
        await networkRemoveAll()
        guard session.account == account, self.dateSort == dateSort else { return }

        lastVisibleDateRange = nil
        collectionView.setContentOffset(CGPoint(x: collectionView.contentOffset.x, y: -collectionView.adjustedContentInset.top), animated: false)
        await loadDataSource()
        searchNewMedia()
    }

    func searchNewMedia() {
        timerSearchNewMedia?.invalidate()

        timerSearchNewMedia = Timer.scheduledTimer(withTimeInterval: timeIntervalSearchNewMedia, repeats: false) { [weak self] _ in
            guard let self else {
                return
            }
            self.searchMediaTask?.cancel()
            self.searchMediaTask = Task { [weak self] in
                guard let self else {
                    return
                }
                await self.searchMediaUI()
            }
        }
    }

    // MARK: - NotificationCenter

    func networkRemoveAll() async {
        searchMediaTask?.cancel()
        searchMediaTask = nil
        timerSearchNewMedia?.invalidate()
        timerSearchNewMedia = nil

        let tasks = await networking.getAllDataTask()
        for task in tasks.filter({ $0.taskDescription == global.taskDescriptionMediaSearch }) {
            task.cancel()
        }
    }

    @objc func enterForeground(_ notification: NSNotification) {
        Task { [weak self] in
            await self?.loadDataSource()
        }
        searchNewMedia()
    }

    func buildMediaPhotoVideo(columnCount: Int) {
        var pointSize: CGFloat = 0

        switch columnCount {
        case 0...1: pointSize = 60
        case 2...3: pointSize = 30
        case 4...5: pointSize = 25
        default: pointSize = 20
        }
        if let image = UIImage(systemName: "photo.fill", withConfiguration: UIImage.SymbolConfiguration(pointSize: pointSize))?.withTintColor(.systemGray4, renderingMode: .alwaysOriginal) {
            photoImage = image
        }
        if let image = UIImage(systemName: "video.fill", withConfiguration: UIImage.SymbolConfiguration(pointSize: pointSize))?.withTintColor(.systemGray4, renderingMode: .alwaysOriginal) {
            videoImage = image
        }
    }

    @MainActor
    func updateImageCacheWindow(force: Bool = false) {
        guard !dataSource.compactMetadatas.isEmpty else {
            return
        }

        let visibleIndexPaths = collectionView.indexPathsForVisibleItems.sorted()

        let centerIndex: Int

        if !visibleIndexPaths.isEmpty {
            let centerIndexPath = visibleIndexPaths[visibleIndexPaths.count / 2]

            guard let visibleCenterIndex = dataSource.globalIndex(for: centerIndexPath) else {
                return
            }

            centerIndex = visibleCenterIndex
        } else {
            centerIndex = 0
        }

        imageCache.updateImageCacheWindow(
            imageCacheWindowItems: dataSource.imageCacheWindowItems,
            centerIndex: centerIndex,
            numberOfColumns: numberOfColumns,
            viewWidth: collectionView.bounds.width,
            session: session,
            force: force
        )
    }
}
