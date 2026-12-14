import SwiftUI

/// The search page's Discover section: the uaena source plus links to the top charts.
struct DiscoverSection: View {
    @EnvironmentObject private var store: ToolStore
    var body: some View {
        Section {
            NavigationLink { UaenaSourceView() } label: {
                Label("uaena 软件源", systemImage: "shippingbox")
            }
            .accessibilityIdentifier("discover.uaena-source")
        } header: {
            HStack {
                Text("uaena").font(.title3.weight(.bold)).foregroundStyle(.primary).textCase(nil)
                Spacer()
            }
        }
        if store.settings.showDiscover, AppChart.free.feed(store.settings.store.platform) != nil {
            Section {
                ForEach(AppChart.allCases) { chart in
                    NavigationLink { ChartView(chart: chart) } label: {
                        Label(chart.title, systemImage: chart.symbol)
                    }
                    .accessibilityIdentifier("discover." + chart.rawValue)
                }
            } header: {
                HStack {
                    Text("发现").font(.title3.weight(.bold)).foregroundStyle(.primary).textCase(nil)
                    Spacer()
                }
            }
        }
    }
}

/// One top chart in the current storefront and platform.
struct ChartView: View {
    @EnvironmentObject private var store: ToolStore
    @State var chart: AppChart
    @State private var genre = ChartGenre.all
    @State private var apps: [StoreApp] = []
    @State private var loading = true
    @State private var issue: String?

    private var platform: AppPlatform { store.settings.store.platform }
    /// Another storefront picked on this page; nil follows the search page.
    @State private var region: String?
    private var country: String { region ?? store.settings.store.country }
    private var regions: [String] {
        var list = [store.settings.store.country.uppercased()]
        for code in store.settings.priceRegions.map({ $0.uppercased() }) where !list.contains(code) { list.append(code) }
        return list
    }

    var body: some View {
        List {
            Section {
                Picker("排行榜", selection: $chart) {
                    ForEach(AppChart.allCases) { Text(verbatim: $0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
            } footer: {
                Text(verbatim: "\(StoreRegions.flag(country.uppercased())) \(StoreRegions.name(country.uppercased())) · \(platform.title) · \(genre.title)")
            }
            if let issue, apps.isEmpty {
                Section { InlineIssue(message: issue) { Task { await load() } } }
            } else if loading && apps.isEmpty {
                Section {
                    HStack(spacing: 10) { ProgressView(); Text("正在读取排行榜…").foregroundStyle(.secondary) }
                    AppSkeleton(); AppSkeleton(); AppSkeleton()
                }
            } else if apps.isEmpty {
                Section { Text("这个排行榜暂时没有内容。").foregroundStyle(.secondary) }
            }
            ForEach(Array(apps.enumerated()), id: \.element.id) { index, app in
                Section {
                    NavigationLink { AppDetailView(app: app) } label: {
                        // The rank leads the category line, so the name keeps the full width.
                        AppRow(app: app, subtitle: ["\(index + 1)", app.displayCategory].filter { !$0.isEmpty }.joined(separator: " · ")) {
                            StoreDownloadActionButton(
                                app: app,
                                idleTitle: store.settings.store.platform.supportsIPA ? (app.isFree ? "获取" : app.priceLabel) : "获取 PKG",
                                filled: false,
                                insideNavigationLink: true,
                                alignment: .center,
                                idleAccessibilityLabel: AppText.text("获取 \(app.name)")
                            )
                        }
                    }
                    .contextMenu {
                        Button(store.isFavorite(app) ? "取消关注" : "关注", systemImage: store.isFavorite(app) ? "bell.slash" : "bell") {
                            store.toggleFavorite(app); UX.feedback()
                        }
                    }
                }
            }
        }
        .toolPage().navigationTitle(chart.title).navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .compatibleTopBarTrailing) {
                Menu {
                    ForEach(regions, id: \.self) { code in
                        Button { region = code == store.settings.store.country.uppercased() ? nil : code } label: {
                            if code == country.uppercased() { Label(StoreRegions.flag(code) + " " + StoreRegions.name(code), systemImage: "checkmark") }
                            else { Text(StoreRegions.flag(code) + " " + StoreRegions.name(code)) }
                        }
                    }
                } label: {
                    Text(verbatim: StoreRegions.flag(country.uppercased())).font(.title3).frame(minWidth: 44, minHeight: 44)
                }
                .accessibilityLabel(AppText.text("榜单地区：\(StoreRegions.name(country.uppercased()))"))
                .accessibilityIdentifier("chart.region")
            }
            if platform != .macOS {
                ToolbarItem(placement: .compatibleTopBarTrailing) {
                    Menu {
                        Picker("分类", selection: $genre) {
                            ForEach(ChartGenre.allCases) { Text(verbatim: $0.title).tag($0) }
                        }
                    } label: {
                        Image(systemName: genre == .all ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill")
                            .frame(minWidth: 44, minHeight: 44)
                    }
                    .accessibilityLabel(AppText.text("分类：\(genre.title)"))
                }
            }
        }
        .task(id: "\(chart.rawValue)-\(genre.rawValue)-\(country)-\(platform.rawValue)") { await load() }
    }

    private func load() async {
        loading = true; issue = nil; apps = []
        defer { loading = false }
        do {
            let next = try await ChartService.apps(chart, platform: platform, country: country, genre: genre)
            guard !Task.isCancelled else { return }
            apps = next
        } catch is CancellationError {
        } catch {
            if !Task.isCancelled { issue = error.localizedDescription; apps = [] }
        }
    }
}

/// The shared uaena source: apps published by 豆包 and 工藤新一.
/// The list is read live from the source, so new releases appear here
/// without updating the store. Downloads go through the existing
/// link-download queue; the IPA still needs the user's own certificate.
struct UaenaSourceView: View {
    @EnvironmentObject private var store: ToolStore
    @EnvironmentObject private var manager: DownloadManager
    @State private var apps: [UaenaSourceApp] = []
    @State private var loading = true
    @State private var issue: String?

    static let sourceURL = URL(string: "https://i.zxcvbnm123.kdns.fr/src-1c420088e842da93/source.json")!

    var body: some View {
        List {
            if let issue, apps.isEmpty {
                Section { InlineIssue(message: issue) { Task { await load() } } }
            } else if loading && apps.isEmpty {
                Section {
                    HStack(spacing: 10) { ProgressView(); Text("正在读取软件源…").foregroundStyle(.secondary) }
                }
            } else if apps.isEmpty {
                Section { Text("软件源暂时没有应用。").foregroundStyle(.secondary) }
            }
            ForEach(apps) { app in
                Section {
                    HStack(spacing: 12) {
                        AsyncImage(url: app.iconURL) { image in
                            image.resizable().scaledToFill()
                        } placeholder: {
                            Image(systemName: "app").foregroundStyle(.secondary)
                        }
                        .frame(width: 48, height: 48)
                        .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(verbatim: app.name).font(.headline)
                            Text(verbatim: app.detailLine).font(.subheadline).foregroundStyle(.secondary)
                            if !app.subtitle.isEmpty {
                                Text(verbatim: app.subtitle).font(.footnote).foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                        Button("下载") { download(app) }
                            .buttonStyle(.bordered)
                            .accessibilityIdentifier("uaena-source.download." + app.bundleIdentifier)
                    }
                    .padding(.vertical, 4)
                }
            }
            Section {
                Text("未签名 IPA，下载后在「下载」里用自己的证书签名安装。")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        .toolPage().navigationTitle("uaena 软件源").navigationBarTitleDisplayMode(.inline)
        .refreshable { await load() }
        .task { await load() }
    }

    private func download(_ app: UaenaSourceApp) {
        do {
            try manager.enqueueURL(app.downloadURL)
            store.infoMessage = AppText.text("已开始下载")
        } catch {
            store.errorMessage = error.localizedDescription
        }
    }

    private func load() async {
        loading = true; issue = nil
        defer { loading = false }
        do {
            var request = URLRequest(url: Self.sourceURL)
            request.cachePolicy = .reloadIgnoringLocalCacheData
            request.timeoutInterval = 20
            let (data, response) = try await URLSession.shared.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else {
                throw ToolError.message(AppText.text("软件源读取失败"))
            }
            let decoded = try JSONDecoder().decode(UaenaSourceFeed.self, from: data)
            guard !Task.isCancelled else { return }
            apps = decoded.apps
        } catch is CancellationError {
        } catch {
            if !Task.isCancelled { issue = error.localizedDescription }
        }
    }
}

private struct UaenaSourceFeed: Decodable {
    let apps: [UaenaSourceApp]
}

private struct UaenaSourceApp: Decodable, Identifiable {
    let name: String
    let bundleIdentifier: String
    let version: String
    let build: String?
    let subtitle: String
    let downloadURL: URL
    let iconURL: URL?
    let size: String?

    var id: String { bundleIdentifier + "-" + version }

    var detailLine: String {
        var parts = ["版本 " + version]
        if let build, !build.isEmpty { parts[0] += " (\(build))" }
        if let bytes = size.flatMap({ Int64($0) }), bytes > 0 {
            parts.append(ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file))
        }
        return parts.joined(separator: " · ")
    }

    enum CodingKeys: String, CodingKey {
        case name, bundleIdentifier, version, build, subtitle, downloadURL, iconURL, size
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        name = try container.decode(String.self, forKey: .name)
        bundleIdentifier = try container.decode(String.self, forKey: .bundleIdentifier)
        version = try container.decode(String.self, forKey: .version)
        build = try container.decodeIfPresent(String.self, forKey: .build)
        subtitle = (try container.decodeIfPresent(String.self, forKey: .subtitle)) ?? ""
        downloadURL = try container.decode(URL.self, forKey: .downloadURL)
        iconURL = try container.decodeIfPresent(URL.self, forKey: .iconURL)
        size = try container.decodeIfPresent(String.self, forKey: .size)
    }
}
