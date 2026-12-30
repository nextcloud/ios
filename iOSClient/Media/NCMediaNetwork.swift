// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2026 Marino Faggiana
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import NextcloudKit
import Alamofire

final class NCMediaNetwork {
    private static let captureDateProperty = "nc:metadata-photos-original_date_time"

    enum DateSort: String, Sendable {
        case modified = "date"
        case captured = "datePhotosOriginal"

        /// The date Media is sorted by for the account: the one picked in its filter menu, or the date last
        /// modified on a server that cannot sort by the date taken (before Nextcloud 33).
        @MainActor
        static func chosen(account: String) -> DateSort {
            guard let capabilities = NCNetworking.shared.capabilities[account],
                  NCBrandOptions.shared.isServerVersion(capabilities, greaterOrEqualTo: .v33) else {
                return .modified
            }
            let layout = NCManageDatabase.shared.getLayoutForView(account: account, key: NCGlobal.shared.layoutViewMedia, serverUrl: "", layoutType: NCGlobal.shared.mediaLayoutRatio)
            return DateSort(rawValue: layout.sort) ?? .captured
        }

        func date(for metadata: tableMetadata) -> Date {
            switch self {
            case .modified: metadata.date as Date
            case .captured: metadata.datePhotosOriginal as Date
            }
        }

        func date(for file: NKFile) -> Date {
            switch self {
            case .modified: file.date
            case .captured: file.datePhotosOriginal ?? file.date
            }
        }
    }

    /// Returns whether the server had at least `limit` files in the range: then the page does not reach `lastDate`,
    /// and files older than its last one were not searched. Hidden files count, as the server counts them.
    /// `complete` is false when a search failed or was skipped: the page can be shown, but files missing from it
    /// may still exist, so it cannot show what was deleted. nil when nothing could be searched.
    @MainActor
    @discardableResult
    func searchMediaPage(path: String,
                         firstDate: Date,
                         lastDate: Date,
                         account: String,
                         dateSort: DateSort,
                         paginate: Bool,
                         limit: Int,
                         filter: NCMediaFilter = .all,
                         taskDescription: String = NCGlobal.shared.taskDescriptionMediaSearch,
                         update: @escaping (_ files: [NKFile]) async -> Void) async -> (reachedLimit: Bool, complete: Bool)? {
        guard let nkSession = NextcloudKit.shared.nkCommonInstance.nksessions.session(forAccount: account) else {
            return nil
        }
        let href = "/files/" + nkSession.userId + path
        let modifiedProperty = "d:" + NCGlobal.shared.mediaPropOrder
        let modifiedFirstDate = firstDate.formatted(using: "yyyy-MM-dd'T'HH:mm:ssZZZZZ")
        let modifiedLastDate = lastDate.formatted(using: "yyyy-MM-dd'T'HH:mm:ssZZZZZ")
        let favoritesOnly = filter == .favorites
        let days = filter == .onThisDay ? NCMediaFilter.onThisDayIntervals() : []
        let modifiedDays = days.map {
            (start: $0.start.formatted(using: "yyyy-MM-dd'T'HH:mm:ssZZZZZ"), end: $0.end.formatted(using: "yyyy-MM-dd'T'HH:mm:ssZZZZZ"))
        }
        let capturedDays = days.map {
            (start: String(Int64($0.start.timeIntervalSince1970)), end: String(Int64($0.end.timeIntervalSince1970)))
        }

        if dateSort == .modified {
            let body = getRequestBodySearchMedia(href: href, elementDate: modifiedProperty,
                                                 lessDate: modifiedFirstDate, greaterDate: modifiedLastDate, limit: String(limit),
                                                 favoritesOnly: favoritesOnly, days: modifiedDays)
            let count = await search(urlBase: nkSession.urlBase, account: account, body: body, paginate: paginate, taskDescription: taskDescription) { files in
                await update(files.sorted { $0.date > $1.date })
            }
            // A search that fails on a later page has already sent its first pages.
            return ((count ?? 0) >= limit, count != nil)
        }

        // DAV can sort by either property, but cannot order by a fallback expression.
        // Fetch the top results for each disjoint set before applying the shared limit.
        let capturedFirstDate = Int64(firstDate.timeIntervalSince1970.rounded(.down))
        let capturedLastDate = max(1, Int64(lastDate.timeIntervalSince1970.rounded(.up)))
        var files: [NKFile] = []
        var capturedSucceeded = true
        var capturedCount = 0
        let searchesCaptured = capturedFirstDate >= capturedLastDate
        if searchesCaptured {
            let capturedBody = getRequestBodySearchMedia(href: href, elementDate: Self.captureDateProperty,
                                                         lessDate: String(capturedFirstDate), greaterDate: String(capturedLastDate), limit: String(limit),
                                                         favoritesOnly: favoritesOnly, days: capturedDays)
            let count = await search(urlBase: nkSession.urlBase, account: account, body: capturedBody, paginate: paginate, taskDescription: taskDescription, update: {
                files.append(contentsOf: $0)
            })
            capturedSucceeded = count != nil
            capturedCount = count ?? 0
            guard !Task.isCancelled else {
                return nil
            }
            if !capturedSucceeded {
                // Some servers cannot order by indexed metadata (nextcloud/server#64383).
                // Search by modification date instead, so the page is not left empty.
                nkLog(warning: "Media search by capture date failed, searching by modification date")
            }
        }

        // Files without a capture date are only those the server has not indexed yet.
        // If the capture-date search failed, this searches all files by modification date.
        let fallbackBody = getRequestBodySearchMedia(href: href, elementDate: modifiedProperty,
                                                     lessDate: modifiedFirstDate, greaterDate: modifiedLastDate, limit: String(limit),
                                                     missingCaptureDate: capturedSucceeded, favoritesOnly: favoritesOnly, days: modifiedDays)
        // If this search fails, keep the captured results instead of dropping the whole page.
        let fallbackCount = await search(urlBase: nkSession.urlBase, account: account, body: fallbackBody, paginate: paginate, taskDescription: taskDescription, update: {
            files.append(contentsOf: $0)
        })
        guard !Task.isCancelled else {
            return nil
        }
        if fallbackCount == nil {
            nkLog(warning: "Media search by modification date failed")
        }

        // Without a unique tie-breaker the server can return a file on two pages (nextcloud/server#65562).
        var seenOcIds = Set<String>()
        let uniqueFiles = files.filter { seenOcIds.insert($0.ocId).inserted }
        let sortedFiles = uniqueFiles.sorted { dateSort.date(for: $0) > dateSort.date(for: $1) }
        // Both searches failed: report nothing, or the caller would take every cached file as deleted.
        guard (searchesCaptured && capturedSucceeded) || fallbackCount != nil else {
            return nil
        }
        await update(Array(sortedFiles.prefix(limit)))
        let reachedLimit = capturedCount >= limit || (fallbackCount ?? 0) >= limit || sortedFiles.count >= limit
        return (reachedLimit, searchesCaptured && capturedSucceeded && fallbackCount != nil)
    }

    /// Returns how many files the server sent, hidden ones included, or nil if the search failed.
    @MainActor
    private func search(urlBase: String,
                        account: String,
                        body: String,
                        paginate: Bool,
                        taskDescription: String,
                        update: ([NKFile]) async -> Void) async -> Int? {
        let nkComm = NextcloudKit.shared.nkCommonInstance
        let httpBody = Data(body.utf8)
        var paginateToken: String?
        let paginateCount = 200
        var paginateOffset = 0
        var count = 0

        while !Task.isCancelled {
            let options = NKRequestOptions(timeout: 180,
                                           taskDescription: taskDescription,
                                           paginate: paginate,
                                           paginateToken: paginateToken,
                                           paginateOffset: paginateOffset,
                                           paginateCount: paginateCount,
                                           queue: .global(qos: .utility))

            let results = await NextcloudKit.shared.searchAsync(serverUrl: urlBase, httpBody: httpBody, showHiddenFiles: true, includeHiddenFiles: [], account: account, options: options)
            guard results.error == .success, let files = results.files, !Task.isCancelled else {
                return nil
            }
            count += files.count

            // Server offsets include hidden files.
            await update(files.filter { !NCMediaNetwork.isHiddenFile($0) })
            let headers = results.responseData?.response?.allHeaderFields
            guard paginate,
                  nkComm.findHeader("x-nc-paginate", allHeaderFields: headers) == "true",
                  files.count == paginateCount else {
                return count
            }
            paginateToken = nkComm.findHeader("x-nc-paginate-token", allHeaderFields: headers) ?? paginateToken
            paginateOffset += paginateCount
        }
        return nil
    }

    static func isHiddenFile(_ file: NKFile) -> Bool {
        let pathComponents = (file.path as NSString).pathComponents + [file.fileName]
        return pathComponents.contains { $0.hasPrefix(".") }
    }

    internal func getRequestBodySearchMedia(href: String,
                                            elementDate: String,
                                            lessDate: String,
                                            greaterDate: String,
                                            limit: String,
                                            missingCaptureDate: Bool = false,
                                            favoritesOnly: Bool = false,
                                            days: [(start: String, end: String)] = []) -> String {
        let escapedHref = href.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
        let captureDateProperty = Self.captureDateProperty
        let captureDateFilter = missingCaptureDate ? """
            <d:or>
                <d:not>
                    <d:is-defined><d:prop><\(captureDateProperty)/></d:prop></d:is-defined>
                </d:not>
                <d:lte>
                    <d:prop><\(captureDateProperty)/></d:prop>
                    <d:literal>0</d:literal>
                </d:lte>
            </d:or>
            """ : ""
        // Let the server skip everything else, instead of paging through the whole library for a favorite.
        let favoriteFilter = favoritesOnly ? """
            <d:eq>
                <d:prop><oc:favorite/></d:prop>
                <d:literal>1</d:literal>
            </d:eq>
            """ : ""
        // "On this day": the date must fall in one of the given days, start inclusive, end exclusive.
        let dayRanges = days.map { day in
            """
                <d:and>
                    <d:gte>
                        <d:prop><\(elementDate)/></d:prop>
                        <d:literal>\(day.start)</d:literal>
                    </d:gte>
                    <d:lt>
                        <d:prop><\(elementDate)/></d:prop>
                        <d:literal>\(day.end)</d:literal>
                    </d:lt>
                </d:and>
            """
        }
        let dayFilter = dayRanges.isEmpty ? "" : "<d:or>\n" + dayRanges.joined(separator: "\n") + "\n</d:or>"
        let request = """
        <?xml version=\"1.0\"?>
        <d:searchrequest xmlns:d=\"DAV:\" xmlns:oc=\"http://owncloud.org/ns\" xmlns:nc=\"http://nextcloud.org/ns\">
            <d:basicsearch>

            <!-- ====================================================== -->
            <!-- SELECT: return the Nextcloud internal object           -->
            <!-- ====================================================== -->

            <d:select>
                <d:prop>
                    <id xmlns="http://owncloud.org/ns"/>
                    <fileid xmlns="http://owncloud.org/ns"/>
                    <permissions xmlns="http://owncloud.org/ns"/>
                    <favorite xmlns="http://owncloud.org/ns"/>
                    <d:getetag/>
                    <d:getlastmodified />
                    <upload_time xmlns="http://nextcloud.org/ns"/>
                    <size xmlns="http://owncloud.org/ns"/>
                    <has-preview xmlns="http://nextcloud.org/ns"/>
                    <metadata-files-live-photo xmlns="http://nextcloud.org/ns"/>
                    <metadata-photos-gps xmlns="http://nextcloud.org/ns"/>
                    <metadata-blurhash xmlns="http://nextcloud.org/ns"/>
                    <\(captureDateProperty)/>
                </d:prop>
            </d:select>

            <!-- ===================================================== -->
            <!-- FROM: recursive search starting from the given href   -->
            <!-- ===================================================== -->

            <d:from>
                <d:scope>
                    <d:href>\(escapedHref)</d:href>
                    <d:depth>infinity</d:depth>
                </d:scope>
            </d:from>

            <!-- ===================================================== -->
            <!-- WHERE:                                                -->
            <!-- 1) Filter only image and video content types          -->
            <!-- 2) Apply a date range on elementDate                  -->
            <!-- ===================================================== -->

            <d:where>
                <d:and>

                    <!-- Media type filter -->
                    <d:or>
                        <d:like>
                            <d:prop><d:getcontenttype/></d:prop>
                            <d:literal>image/%</d:literal>
                        </d:like>
                        <d:like>
                            <d:prop><d:getcontenttype/></d:prop>
                            <d:literal>video/%</d:literal>
                        </d:like>
                    </d:or>

                    <!-- Date / numeric range filter LTE / GTE -->
                    <d:and>
                        <d:lte>
                            <d:prop><\(elementDate)/></d:prop>
                            <d:literal>\(lessDate)</d:literal>
                        </d:lte>
                        <d:gte>
                            <d:prop><\(elementDate)/></d:prop>
                            <d:literal>\(greaterDate)</d:literal>
                        </d:gte>
                    </d:and>
                    \(captureDateFilter)
                    \(favoriteFilter)
                    \(dayFilter)
                </d:and>
            </d:where>

            <!-- ===================================================== -->
            <!-- ORDER BY:                                             -->
            <!-- Primary sort on elementDate (descending)              -->
            <!-- Secondary sort on displayname for deterministic order -->
            <!-- ===================================================== -->

            <d:orderby>
                <d:order>
                    <d:prop><\(elementDate)/></d:prop>
                    <d:descending/>
                </d:order>
                <d:order>
                    <d:prop><d:displayname/></d:prop>
                    <d:descending/>
                </d:order>
            </d:orderby>

            <!-- ===================================================== -->
            <!-- LIMIT: maximum number of results returned             -->
            <!-- ===================================================== -->

            <d:limit>
                <d:nresults>\(limit)</d:nresults>
            </d:limit>

            </d:basicsearch>
        </d:searchrequest>
        """
        return request
    }
}

extension Date {
    func formatted(using format: String) -> String {
        NKLogFileManager.shared.convertDate(self, format: format)
    }
}
