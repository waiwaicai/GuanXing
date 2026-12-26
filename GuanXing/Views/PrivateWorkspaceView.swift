import Observation
import GuanXingCore
import SwiftUI

/// 三点打开的独立空间。只使用快照中已安装的成人源和本会话的续播；不挂载普通发现/搜索。
struct PrivateSectionsView: View {
    let item: VodItem
    let snapshot: PrivateCatalogSnapshot
    @Environment(AppModel.self) private var app
    @State private var mode: WorkspaceMode = .discover
    @State private var managementReady = false
    @State private var managerPane: PrivateManagerPane
    @State private var searchCompleted = false
    @State private var selectedSourceID: String
    @State private var model = PrivateCatalogPageModel(sourceID: "")
    @State private var searchText = ""
    @State private var searching = false
    @State private var searchResult: [VodItem] = []
    @State private var searchFailures: [String] = []
    @State private var searchGeneration = 0
    @State private var searchTask: Task<Void, Never>?

    private enum WorkspaceMode: Hashable { case discover, search, sources, manage }

    init(item: VodItem, snapshot: PrivateCatalogSnapshot) {
        self.item = item
        self.snapshot = snapshot
        _managerPane = State(initialValue: PrivateManagerPane(snapshot: snapshot, item: item))
        let available = Self.availableSources(snapshot)
        let requested = available.contains { $0.id == item.sourceID } ? item.sourceID : available.first?.id
        _selectedSourceID = State(initialValue: requested ?? "")
    }

    private static func availableSources(_ snapshot: PrivateCatalogSnapshot) -> [VodSource] {
        snapshot.sources.filter { $0.isEnabled && $0.isAdult }
    }

    private var selectedSource: VodSource? {
        Self.availableSources(snapshot).first { $0.id == selectedSourceID }
    }

    var body: some View {
        VStack(spacing: 0) {
            workspaceTabs
            if mode == .manage, managementReady { managerPane.content }
            else if mode == .manage { ProgressView("正在打开管理…").tint(GXTheme.gold).frame(maxWidth: .infinity, maxHeight: .infinity) }
            else if selectedSource == nil { emptySources }
            else { content }
        }
        .gxScreenBackground()
        .navigationTitle("隐私")
        .navigationBarTitleDisplayMode(.inline)
        .task { await refreshDiscovery() }
        .onChange(of: selectedSourceID) { _, _ in
            searchTask?.cancel()
            searchGeneration += 1
            searching = false
            searchCompleted = false
            searchResult = []
            searchFailures = []
        }
        .onChange(of: availableIDs) { _, ids in
            if !ids.contains(selectedSourceID) {
                selectedSourceID = ids.first ?? ""
                searchTask?.cancel()
            }
        }
        .onDisappear { searchTask?.cancel(); searchGeneration += 1 }
        .task {
            managerPane.app = app
            if managerPane.library == nil { managerPane.library = PrivateInterfaceView.make(snapshot: snapshot, item: item) }
            managementReady = true
        }
    }

    private var availableIDs: [String] { Self.availableSources(snapshot).map(\.id) }

    private var workspaceTabs: some View {
        HStack(spacing: 6) {
            tab("发现", icon: "sparkles.tv", mode: .discover)
            tab("搜索", icon: "magnifyingglass", mode: .search)
            tab("片源", icon: "antenna.radiowaves.left.and.right", mode: .sources)
            tab("管理", icon: "slider.horizontal.3", mode: .manage)
                .accessibilityLabel("隐私管理")
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .background(GXTheme.surface)
    }

    private func tab(_ title: String, icon: String, mode: WorkspaceMode) -> some View {
        Button { self.mode = mode } label: {
            Label(title, systemImage: icon).font(.caption.weight(.semibold))
                .frame(maxWidth: .infinity).frame(minHeight: 38)
                .foregroundStyle(self.mode == mode ? GXTheme.background : GXTheme.secondaryText)
                .background(self.mode == mode ? GXTheme.gold : Color.clear, in: RoundedRectangle(cornerRadius: 10))
        }.buttonStyle(.plain)
    }

    private var emptySources: some View {
        VStack(spacing: 12) {
            Image(systemName: "lock.doc").font(.title2).foregroundStyle(GXTheme.gold)
            Text("还没有启用的成人源").foregroundStyle(.white)
            Text("在「管理」安装或启用成人源，然后回到这里浏览。").font(.caption).foregroundStyle(GXTheme.secondaryText)
                .multilineTextAlignment(.center)
            Button("打开管理") { mode = .manage }.foregroundStyle(GXTheme.gold)
        }.padding(24).frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder private var content: some View {
        switch mode {
        case .discover: discover
        case .search: search
        case .sources: sources
        case .manage: managerPane.content
        }
    }

    private var sourcePicker: some View {
        Menu {
            ForEach(Self.availableSources(snapshot)) { source in
                Button { selectedSourceID = source.id } label: {
                    if source.id == selectedSourceID { Label(source.name, systemImage: "checkmark") } else { Text(source.name) }
                }
            }
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "antenna.radiowaves.left.and.right")
                Text(selectedSource?.name ?? "选择成人源").lineLimit(1)
                Spacer()
                Image(systemName: "chevron.up.chevron.down").font(.caption2)
            }
            .font(.subheadline.weight(.medium)).foregroundStyle(.white)
            .padding(.horizontal, 14).frame(minHeight: 44)
            .background(GXTheme.surface, in: RoundedRectangle(cornerRadius: 12))
        }.buttonStyle(.plain).accessibilityLabel("切换当前隐私源")
    }

    private var discover: some View {
        VStack(spacing: 0) {
            sourcePicker.padding(.horizontal, 16).padding(.top, 10)
            List {
                if !model.categories.isEmpty {
                    Section("分类") {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(model.categories) { category in
                                    Button(category.name) { changeCategory(category.id) }
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(category.id == model.selectedCategory ? GXTheme.background : .white)
                                        .padding(.horizontal, 13).frame(minHeight: 38)
                                        .background(category.id == model.selectedCategory ? GXTheme.gold : GXTheme.surfaceElevated, in: Capsule())
                                }
                            }.padding(.vertical, 5)
                        }.listRowInsets(EdgeInsets(top: 5, leading: 12, bottom: 5, trailing: 12))
                    }
                }
                Section("\(selectedSource?.name ?? "") · 最新") {
                    ForEach(model.items) { entry in
                        NavigationLink(value: PrivateEntry.detail(entry)) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(entry.name).font(.subheadline).foregroundStyle(.white).lineLimit(2)
                                Text("由 \(entry.sourceName) 提供").font(.caption2).foregroundStyle(GXTheme.secondaryText).lineLimit(1)
                            }.padding(.vertical, 5)
                        }.listRowBackground(GXTheme.surface)
                    }
                    if let error = model.failure, model.items.isEmpty {
                        Text(error).font(.caption).foregroundStyle(GXTheme.secondaryText).listRowBackground(GXTheme.surface)
                        Button("重新加载") { Task { if let source = selectedSource { await model.load(source: source, category: model.selectedCategory) } } }.foregroundStyle(GXTheme.gold).listRowBackground(GXTheme.surface)
                    } else if model.loading && model.items.isEmpty {
                        ProgressView().tint(GXTheme.gold).frame(maxWidth: .infinity).frame(minHeight: 42).listRowBackground(GXTheme.surface)
                    } else if model.items.isEmpty {
                        Text("当前分类暂时没有影片。").font(.caption).foregroundStyle(GXTheme.secondaryText).listRowBackground(GXTheme.surface)
                    } else if model.page < model.pageCount {
                        Button(model.loading ? "加载中…" : "加载更多") { loadMore() }
                            .foregroundStyle(GXTheme.gold).disabled(model.loading).listRowBackground(GXTheme.surface)
                    }
                }.listRowBackground(GXTheme.surface)
            }
            .listStyle(.plain).scrollContentBackground(.hidden).scrollIndicators(.hidden)
            .refreshable { if let source = selectedSource { await model.load(source: source, category: model.selectedCategory) } }
        }
    }

    private var search: some View {
        List {
            Section {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass").foregroundStyle(GXTheme.secondaryText)
                    TextField("", text: $searchText, prompt: Text("搜索当前成人源").foregroundStyle(GXTheme.secondaryText))
                        .foregroundStyle(.white).autocorrectionDisabled().textInputAutocapitalization(.never)
                        .submitLabel(.search).onSubmit { runSearch() }
                    Button("搜索") { runSearch() }.foregroundStyle(GXTheme.gold).disabled(!canSearch)
                }.padding(.vertical, 7)
            }.listRowBackground(GXTheme.surface)
            Section {
                sourcePicker
            }.listRowBackground(GXTheme.surface)
            if !searchResult.isEmpty {
                Section("找到 \(searchResult.count) 部") {
                    ForEach(searchResult) { entry in
                        NavigationLink(value: PrivateEntry.detail(entry)) {
                            Text(entry.name).font(.subheadline).foregroundStyle(.white).lineLimit(2).padding(.vertical, 4)
                        }.listRowBackground(GXTheme.surface)
                    }
                }
            }
            if !searchFailures.isEmpty {
                Text("搜索暂不可用：" + searchFailures.joined(separator: "、") + "。请稍后重试，或切换其他已启用成人源。")
                    .font(.caption).foregroundStyle(GXTheme.danger).listRowBackground(GXTheme.surface)
            }
        }
        .overlay {
            if searching {
                VStack(spacing: 10) {
                    ProgressView().tint(GXTheme.gold)
                    Text("正在搜索 \(selectedSource?.name ?? "当前成人源")…")
                        .font(.caption).foregroundStyle(GXTheme.secondaryText)
                }.padding(20).background(GXTheme.surface, in: RoundedRectangle(cornerRadius: 14))
            } else if searchResult.isEmpty, searchFailures.isEmpty, searchCompleted {
                Text(searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "输入片名后点搜索；只在当前成人源内查找。" : "没有找到匹配的影片。")
                    .font(.caption).foregroundStyle(GXTheme.secondaryText).padding(24).multilineTextAlignment(.center).allowsHitTesting(false)
            }
        }
        .listStyle(.plain).scrollContentBackground(.hidden).scrollIndicators(.hidden)
    }

    private var canSearch: Bool {
        selectedSource != nil && !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !searching
    }

    private func runSearch() {
        searchTask?.cancel()
        searchGeneration += 1
        let generation = searchGeneration
        let value = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, let source = selectedSource else { searchResult = []; searching = false; return }
        searchResult = []
        searchFailures = []
        searchCompleted = false
        searching = true
        searchTask = Task {
            do {
                let found = try await PrivateCatalogClient(source: source).search(keyword: value, maximumPages: 1)
                guard !Task.isCancelled, generation == searchGeneration else { return }
                searchResult = found.filter { $0.sourceID == source.id }
            } catch {
                guard !Task.isCancelled, generation == searchGeneration else { return }
                searchResult = []
                searchFailures = [source.name]
            }
            if generation == searchGeneration { searching = false; searchCompleted = true }
        }
    }

    private var sources: some View {
        List {
            Section("已启用的成人源") {
                sourcePicker
                ForEach(Self.availableSources(snapshot)) { source in
                    Button { selectedSourceID = source.id; mode = .discover } label: {
                        HStack(spacing: 10) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(source.name).foregroundStyle(.white).lineLimit(1)
                                Text(source.host).font(.caption2).foregroundStyle(GXTheme.secondaryText).lineLimit(1)
                            }
                            Spacer()
                            Text(source.id == selectedSourceID ? "当前" : "浏览").font(.caption).foregroundStyle(GXTheme.gold)
                        }.contentShape(Rectangle()).frame(minHeight: 38)
                    }.buttonStyle(.plain).listRowBackground(GXTheme.surface)
                }
            }.listRowBackground(GXTheme.surface)
        }.listStyle(.plain).scrollContentBackground(.hidden).scrollIndicators(.hidden)
    }

    private func refreshDiscovery() async {
        guard model.items.isEmpty, model.failure == nil, let source = selectedSource else { return }
        await model.load(source: source)
    }

    private func changeCategory(_ id: String) {
        guard id != model.selectedCategory, let source = selectedSource else { return }
        Task { await model.load(source: source, category: id) }
    }

    private func loadMore() {
        guard let source = selectedSource else { return }
        Task { await model.loadMore(source: source) }
    }
}

@MainActor @Observable
final class PrivateManagerPane {
    let snapshot: PrivateCatalogSnapshot
    let item: VodItem
    weak var app: AppModel?
    var library: PrivateInterfaceView?
    init(snapshot: PrivateCatalogSnapshot, item: VodItem) { self.snapshot = snapshot; self.item = item }
    @ViewBuilder var content: some View {
        if let app, let library { library.environment(app).environment(AppRouter()) }
        else { Text("请输入隐私订阅后，再管理此空间。").font(.caption).foregroundStyle(GXTheme.secondaryText) }
    }
}
