// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2025 Marino Faggiana
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI

// MARK: - Main View

struct TransfersView: View {
    @StateObject private var model: TransfersViewModel

    init(session: NCSession.Session? = nil, previewMetadatas: [tableMetadata]? = nil) {
        if let previewMetadatas {
            let previewSession = NCSession.Session(account: "", urlBase: "", user: "", userId: "")
            let model = TransfersViewModel(session: previewSession)
            model.metadatas = previewMetadatas
            _model = StateObject(wrappedValue: model)
        } else if let session {
            _model = StateObject(wrappedValue: TransfersViewModel(session: session))
        } else {
            fatalError("TransfersView must be initialized with either a session or previewItems.")
        }
    }

    private var emptyFilterTitle: String {
        switch model.selectedFilter {
        case .progress:
            return NSLocalizedString("_no_transfer_in_progress_", comment: "")
        case .waiting:
            return NSLocalizedString("_no_transfer_in_waiting_", comment: "")
        case .error:
            return NSLocalizedString("_no_transfer_in_error_", comment: "")
        }
    }

    private var emptyFilterDescription: String {
        switch model.selectedFilter {
        case .progress:
            return NSLocalizedString("_no_transfer_in_progress_sub_", comment: "")
        case .waiting:
            return NSLocalizedString("_no_transfer_in_waiting_sub_", comment: "")
        case .error:
            return NSLocalizedString("_no_transfer_in_error_sub_", comment: "")
        }
    }

    private var emptyFilterSymbol: String {
        switch model.selectedFilter {
        case .progress:
            return "arrow.up.arrow.down.circle"
        case .waiting:
            return "arrow.triangle.2.circlepath"
        case .error:
            return "exclamationmark.triangle"
        }
    }

    var body: some View {
        Group {
            if model.showFlushMessage || (
                model.inWaitingCount == 0 &&
                model.inProgressCount == 0 &&
                model.inErrorCount == 0
            ) {
                EmptyTransfersView(model: model)
            } else if model.metadatas.isEmpty && model.pdfTransfers.isEmpty {
                VStack(spacing: 0) {
                    TransfersSummaryHeader(
                        selectedFilter: model.selectedFilter,
                        inWaitingCount: model.inWaitingCount,
                        inProgressCount: model.inProgressCount,
                        inErrorCount: model.inErrorCount,
                        onSelect: { filter in
                            Task {
                                await model.selectFilter(filter)
                            }
                        }
                    )
                    .font(.headline)
                    .padding(.horizontal, 15)
                    .padding(.vertical, 6)

                    Spacer()

                    ContentUnavailableView(
                        emptyFilterTitle,
                        systemImage: emptyFilterSymbol,
                        description: Text(emptyFilterDescription)
                    )

                    Spacer()
                }
            } else {
                List {
                    Section(header: TransfersSummaryHeader(
                        selectedFilter: model.selectedFilter,
                        inWaitingCount: model.inWaitingCount,
                        inProgressCount: model.inProgressCount,
                        inErrorCount: model.inErrorCount,
                        onSelect: { filter in
                            Task {
                                await model.selectFilter(filter)
                            }
                        }
                    ).font(.headline)) {
                        ForEach(model.pdfTransfers, id: \.id) { edit in
                            PDFTransferRow(model: model, edit: edit)
                        }
                        ForEach(model.metadatas, id: \.ocId) { item in
                            TransferRowView(
                                model: model,
                                item: item,
                                onRetry: {
                                    await model.retry(item: item)
                                },
                                onCancel: {
                                    await model.cancel(item: item)
                                }
                            )
                            .listRowInsets(EdgeInsets())
                            .listRowSeparator(.hidden)
                        }

                        if model.selectedFilter == .waiting,
                           model.inWaitingCount > model.metadatas.count + model.pdfTransfers.count {
                            Text(
                                String(
                                    format: NSLocalizedString("_transfers_waiting_shown_", comment: ""),
                                    model.metadatas.count + model.pdfTransfers.count,
                                    model.inWaitingCount
                                )
                            )
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .center)
                            .padding(.vertical, 12)
                            .listRowSeparator(.hidden)
                        }
                    }
                }
                .listStyle(.plain)
            }
        }
        .task {
            await model.observeTransfers()
        }
    }
}

private struct PDFTransferRow: View {
    @ObservedObject var model: TransfersViewModel
    let edit: NCPDFEditStore.Edit
    @State private var confirmDiscard = false

    private var status: String {
        if edit.intent == .draft { return NSLocalizedString("_pdf_edit_draft_", comment: "") }
        if let failure = edit.failure { return failure }
        return NSLocalizedString(model.selectedFilter == .progress ? "_status_uploading_" : "_status_wait_upload_", comment: "")
    }

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 6) {
                Text(edit.destination).font(.headline)
                Text(status).font(.footnote).foregroundStyle(.secondary)
            }
            Spacer()
            if let url = model.exportURL(edit) {
                ShareLink(item: url) {
                    Image(systemName: "square.and.arrow.up")
                }
                .accessibilityLabel(NSLocalizedString("_share_", comment: ""))
            }
            if model.selectedFilter != .progress {
                if edit.intent != .draft {
                    Button { model.retryPDF(edit) } label: { Image(systemName: "arrow.clockwise") }
                        .accessibilityLabel(NSLocalizedString("_retry_", comment: ""))
                }
                Button(role: .destructive) { confirmDiscard = true } label: { Image(systemName: "trash") }
                    .accessibilityLabel(NSLocalizedString("_discard_changes_", comment: ""))
                    .confirmationDialog(NSLocalizedString("_pdf_edit_discard_", comment: ""), isPresented: $confirmDiscard, titleVisibility: .visible) {
                        Button(NSLocalizedString("_discard_changes_", comment: ""), role: .destructive) {
                            Task { await model.discardPDF(edit) }
                        }
                    }
            }
        }
        .buttonStyle(.borderless)
    }
}

// MARK: - Summary Header

struct TransfersSummaryHeader: View {
    let selectedFilter: TransfersFilter
    let inWaitingCount: Int
    let inProgressCount: Int
    let inErrorCount: Int
    let onSelect: (TransfersFilter) -> Void

    var body: some View {
        HStack(spacing: 8) {
            summaryButton(
                title: "_in_progress_",
                value: inProgressCount,
                filter: .progress
            )

            summaryButton(
                title: "_in_waiting_",
                value: inWaitingCount,
                filter: .waiting
            )

            summaryButton(
                title: "_in_error_",
                value: inErrorCount,
                filter: .error
            )

            Spacer()
        }
        .padding(.vertical, 6)
    }

    private func summaryButton(
        title: String,
        value: Int,
        filter: TransfersFilter
    ) -> some View {
        Button {
            onSelect(filter)
        } label: {
            HStack(spacing: 6) {
                Text(NSLocalizedString(title, comment: ""))
                    .font(.caption)

                Text("\(value)")
                    .font(.caption)
                    .fontWeight(.semibold)
            }
            .foregroundStyle(selectedFilter == filter ? .primary : .secondary)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(
                selectedFilter == filter ? AnyShapeStyle(.ultraThinMaterial) : AnyShapeStyle(.clear),
                in: Capsule()
            )
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Empty State

struct EmptyTransfersView: View {
    @ObservedObject var model: TransfersViewModel
    @State private var flash = false

    var body: some View {
        VStack(spacing: 16) {
            ZStack(alignment: .topTrailing) {
                Image(systemName: flash ? "checkmark.circle" : "arrow.left.arrow.right.circle")
                    .font(.icon(48))
                    .foregroundStyle(flash ? .green : .secondary)
                    .symbolEffect(.bounce, value: flash)
            }

            if flash {
                Text("_update_in_progress_")
                    .font(.headline)
                    .multilineTextAlignment(.center)
            } else {
                Text("_no_transfer_")
                    .font(.headline)
                    .multilineTextAlignment(.center)

                Text("_no_transfer_sub_")
                    .font(.subheadline)
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 24)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: model.showFlushMessage) {
            withAnimation(flash ? .easeInOut(duration: 0.25) : .spring(response: 0.35, dampingFraction: 0.82)) {
                flash = model.showFlushMessage
            }
        }
    }
}

// MARK: - Row

struct TransferRowView: View {
    @ObservedObject var model: TransfersViewModel

    let item: tableMetadata
    let onRetry: () async -> Void
    let onCancel: () async -> Void

    var body: some View {
        VStack(spacing: 8) {
            HStack(alignment: .top, spacing: 12) {
                let status = model.status(for: item)

                ZStack(alignment: .bottomTrailing) {
                    Image(systemName: status.symbol)
                        .font(.icon(30))

                    if model.isAutoUpload(item: item) {
                        Image(systemName: "camera.fill")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(Color(NCBrandColor.shared.customer))
                            .padding(3)
                            .background(.background, in: Circle())
                            .offset(x: 4, y: 4)
                    }
                }
                .frame(width: 36, height: 36)

                VStack(alignment: .leading, spacing: 6) {
                    Text(item.fileName)
                        .font(.headline)

                    if !status.status.isEmpty {
                        Text(status.status)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .padding(.top, 2)
                    }

                    if let wwan = model.wwanWaitInfoIfNeeded(for: item), !wwan.isEmpty {
                        Text(wwan)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .padding(.top, 2)
                    } else if !status.info.isEmpty {
                        Text(status.info)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .padding(.top, 2)
                    }
                }

                Spacer(minLength: 8)

                if model.canRetry(item: item) {
                    Button {
                        Task {
                            await onRetry()
                        }
                    } label: {
                        ZStack {
                            Circle()
                                .stroke(Color.gray.opacity(0.2), lineWidth: 2)
                                .frame(width: 36, height: 36)

                            Image(systemName: "arrow.clockwise")
                                .font(.icon(14, weight: .bold))
                                .foregroundStyle(.primary)
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(NSLocalizedString("_retry_", comment: ""))
                }

                Button {
                    Task {
                        await onCancel()
                    }
                } label: {
                    ZStack {
                        Circle()
                            .stroke(Color.gray.opacity(0.2), lineWidth: 2)
                            .frame(width: 36, height: 36)

                        Circle()
                            .trim(from: 0, to: CGFloat(model.progress(for: item)))
                            .stroke(
                                Color(Color(NCBrandColor.shared.customer)),
                                style: StrokeStyle(lineWidth: 2, lineCap: .round)
                            )
                            .rotationEffect(.degrees(-90))
                            .frame(width: 36, height: 36)
                            .animation(.easeInOut(duration: 0.25), value: model.progress(for: item))

                        Image(systemName: "stop.fill")
                            .font(.icon(14, weight: .bold))
                            .foregroundStyle(.primary)
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel(NSLocalizedString("_cancel_", comment: ""))
            }
            .contentShape(Rectangle())

            Divider()
        }
        .padding(.horizontal, 15)
        .padding(.vertical, 10)
    }
}

// MARK: - SwiftUI Preview

struct TransfersView_Previews: PreviewProvider {
    static var previews: some View {
        let metadatas: [tableMetadata] = [
            tableMetadata(ocId: "1", fileName: "filename 1", status: NCGlobal.shared.metadataStatusWaitCreateFolder),
            tableMetadata(ocId: "2", fileName: "filename 2", size: 7_230_000, status: NCGlobal.shared.metadataStatusUploading),
            tableMetadata(ocId: "3", fileName: "filename 3", size: 5_230_000, status: NCGlobal.shared.metadataStatusDownloading),
            tableMetadata(ocId: "4", fileName: "filename 4", size: 7_230_000, status: NCGlobal.shared.metadataStatusUploadError, sessionError: "Disk full Disk full Disk full Disk full Disk full Disk full Disk full Disk full", errorCode: 1)
        ]

        return TransfersView(previewMetadatas: metadatas)
            .previewDisplayName("Transfers – Preview Items")
    }
}

extension tableMetadata {
    convenience init(ocId: String, fileName: String, size: Int64 = 0, status: Int, sessionError: String = "", errorCode: Int = 0) {
        self.init()

        self.ocId = ocId
        self.fileName = fileName
        self.size = size
        self.status = status
        self.errorCode = errorCode
        self.sessionError = sessionError
    }
}
