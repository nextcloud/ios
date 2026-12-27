// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2026 Marino Faggiana
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI
import MapKit
import NextcloudKit

/// Image-only lower content. Actions and the fixed thumbnail area belong to the shared adaptive panel.
struct NCImageAdaptiveControlsView: View {
    let metadata: NCMediaViewerItem
    let exif: NCExifData?
    let detailView: NCMediaViewerDetailView?
    let canGoPrevious: Bool
    let canGoNext: Bool
    /// False with a single file: the row is left out and its room goes to the controls above.
    var showsPageNavigation = true
    let onPrevious: () -> Void
    let onNext: () -> Void
    /// Where photos were taken: the viewer's pages or, from the photo map, all its photos.
    /// When set, a map of them replaces the information card.
    var mapPins: [(ocId: String, coordinate: CLLocationCoordinate2D)] = []
    var mapInitialPosition: (center: MKMapPoint, scale: Double)?
    var onSelectPin: (_ ocIds: [String], _ position: (center: MKMapPoint, scale: Double)) -> Void = { _, _ in }

    var body: some View {
        GeometryReader { geometry in
            let navigationHeight = showsPageNavigation ? NCMediaAdaptiveControlsLayout.navigationHeight(availableHeight: geometry.size.height) : 0
            let informationHeight = showsPageNavigation ? max(0, geometry.size.height - navigationHeight - NCMediaAdaptiveControlsLayout.spacing) : geometry.size.height
            VStack(spacing: NCMediaAdaptiveControlsLayout.spacing) {
                if mapPins.isEmpty {
                    NCMediaViewerDetailView(metadata: detailView?.metadata ?? metadata, exif: availableExif, showsOnlyAvailableData: true, backgroundStyle: .custom(.clear))
                        .frame(height: informationHeight)
                        .ncAdaptiveControlSurface(shape: .ncAdaptiveIsland)
                } else {
                    photoMap(size: CGSize(width: geometry.size.width, height: informationHeight))
                        .frame(height: informationHeight)
                        .clipShape(.ncAdaptiveIsland)
                }

                // Both islands depend only on available space, never on Info visibility or metadata content.
                if showsPageNavigation {
                    pageActions
                        .frame(height: navigationHeight)
                        .layoutPriority(1)
                }
            }
        }
        .foregroundStyle(Color.ncViewerAdaptiveControlForeground)
        .fontWeight(.bold)
        .tint(Color.ncViewerAdaptiveControlForeground)
    }

    /// One pin per photo: tapping a pin shows its photo above the fold, and paging selects its pin.
    private func photoMap(size: CGSize) -> some View {
        NCImageAdaptiveMapView(
            pins: mapPins,
            currentOcId: metadata.ocId,
            pinColor: NCBrandColor.shared.getElement(account: metadata.account),
            size: size,
            initialPosition: mapInitialPosition,
            onSelect: onSelectPin
        )
    }

    private var pageActions: some View {
        HStack(spacing: NCMediaAdaptiveControlsLayout.spacing) {
            pageButton(systemName: "chevron.left", title: "_previous_media_", isEnabled: canGoPrevious, action: onPrevious)
            pageButton(systemName: "chevron.right", title: "_next_media_", isEnabled: canGoNext, action: onNext)
        }
    }

    private func pageButton(systemName: String, title: String, isEnabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: NCMediaAdaptiveControlsLayout.spacing) {
                Image(systemName: systemName)
                    .font(.system(size: 18, weight: .bold))
                Text(NSLocalizedString(title, comment: ""))
                    .font(.subheadline)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .ncAdaptiveControlSurface(shape: .ncAdaptiveIsland)
            .contentShape(.ncAdaptiveIsland)
        }
        .buttonStyle(.ncAdaptiveControl)
        .disabled(!isEnabled)
        .ncAdaptiveControlOpacity(isEnabled: isEnabled)
    }

    private var availableExif: NCExifData {
        var data = detailView?.exif ?? exif ?? NCExifData()
        let source = detailView?.metadata ?? metadata
        if data.width == nil, source.width > 0 { data.width = source.width }
        if data.height == nil, source.height > 0 { data.height = source.height }
        if data.latitude == nil, data.longitude == nil, source.latitude != 0, source.longitude != 0 {
            data.latitude = source.latitude
            data.longitude = source.longitude
        }
        return data
    }

}

#if DEBUG
#Preview("Adaptive Image - Available Data") {
    NCImageAdaptiveControlsView.previewView(isShowingInformation: false)
}

#Preview("Adaptive Image - Information") {
    NCImageAdaptiveControlsView.previewView(isShowingInformation: true)
}

private extension NCImageAdaptiveControlsView {
    static func previewView(isShowingInformation: Bool) -> some View {
        var metadata = NCMediaViewerItem()
        metadata.ocId = "adaptive-image-preview"
        metadata.fileName = "Waterfall.jpg"
        metadata.fileNameView = metadata.fileName
        metadata.classFile = NKTypeClassFile.image.rawValue
        metadata.size = 1_400_000
        metadata.width = 3000
        metadata.height = 2002
        var exif = NCExifData()
        exif.make = "Nikon"
        exif.model = "Nikon D800E"
        exif.lensModel = "16 mm"
        exif.iso = 200
        exif.lensLength = 16
        exif.apertureValue = 10
        exif.date = Date(timeIntervalSince1970: 1_344_469_000)

        return NCImageAdaptiveControlsView(
            metadata: metadata,
            exif: isShowingInformation ? exif : nil,
            detailView: isShowingInformation ? NCMediaViewerDetailView(metadata: metadata, exif: exif) : nil,
            canGoPrevious: true,
            canGoNext: true,
            onPrevious: {},
            onNext: {}
        )
        .frame(width: 430, height: 330)
        .background(Color.ncViewerBackground(.system))
    }
}
#endif
