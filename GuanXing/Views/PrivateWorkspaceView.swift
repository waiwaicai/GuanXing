import SwiftUI
import GuanXingCore

/// 三点打开的唯一隐私页面。发现、搜索、片源和管理均为普通内容页，绝不嵌入自身。
struct PrivateSectionsView: View {
    let item: VodItem
    let snapshot: PrivateCatalogSnapshot
    @Environment(AppModel.self) private var app
    @Bindable var state: PrivateWorkspaceState
    @State private var mode: WorkspaceMode = .discover
    @State private var searchCompleted = false
    @State private var selectedSourceID = ""
    @State private var model = PrivateCatalogPageModel(sourceID: "")
    @State private var searchText = ""
    @State private var searching = false
    @State private var searchResult: [VodItem] = []
    @State private var searchFailures: [String] = []
    @State private var searchGeneration = 0
    @State private var searchTask: Task<Void, Never>?

    private enum WorkspaceMode: Hashable { case discover, search, sources, manage }

    private var sources: [VodSource] { state.enabled ? state.sources : [] }

    private var selectedSource: VodSource? { sources.first { $0.id == selectedSourceID } }

    private var availableIDs: [String] { sources.map(\.id) }

    var body: some View {
        VStack(spacing: 0) {
            workspaceTabs
            if mode == .manage { PrivateWorkspaceManager(state: state) }
            else if sources.isEmpty { noEnabledSource }
            else { content }
        }
        .gxScreenBackground()
        .navigationTitle("隐私")
        .navigationBarTitleDisplayMode(.inline)
        .task { await refreshDiscovery() }
        .onAppear {
            if selectedSource == nil { selectedSourceID = sources.first?.id ?? "" }
        }
        .onChange(of: state.enabled) { _, _ in resetSelection() }
        .onChange(of: availableIDs) { _, ids in if !ids.contains(selectedSourceID) { resetSelection() } }
        .onChange(of: selectedSourceID) { _, _ in clearSearch() }
        .onDisappear { searchTask?.cancel(); searchGeneration += 1; model.cancelLoads() }
    }

    private var workspaceTabs: some View {
        HStack(spacing: 6) {
            tab("发现", icon: "sparkles.tv", mode: .discover)
            tab("搜索", icon: "magnifyingglass", mode: .search)
            tab("片源", icon: "antenna.radiowaves.left.and.right", mode: .sources)
            tab("管理", icon: "slider.horizontal.3", mode: .manage)
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .background(GXTheme.surface)
    }

    private func tab(_ title: String, icon: String, mode: WorkspaceMode) -> some View {
        Button { self.mode = mode } label: {
            Label(title, systemImage: icon).font(.caption.weight(.semibold))
                .frame(maxWidth: .infinity).frame(minHeight: 44)
                .foregroundStyle(self.mode == mode ? GXTheme.background : GXTheme.secondaryText)
                .background(self.mode == mode ? GXTheme.gold : Color.clear, in: RoundedRectangle(cornerRadius: 10))
        }.buttonStyle(.plain)
    }

    private var noEnabledSource: some View {
        VStack(spacing: 14) {
            Image(systemName: "tray").font(.title2).foregroundStyle(GXTheme.gold)
            Text(state.snapshot.sources.isEmpty ? "当前没有成人源" : "成人源已停用").foregroundStyle(.white)
            Text(state.snapshot.sources.isEmpty ? "打开「管理」，下载内置源或添加订阅地址，然后选择需要启用的源。" : "到「管理」开启一个已安装的成人源。你的已保存配置不会丢失。")
                .font(.caption).foregroundStyle(GXTheme.secondaryText).multilineTextAlignment(.center)
            Button("打开管理") { mode = .manage }.font(.subheadline.weight(.semibold)).foregroundStyle(GXTheme.gold)
                .padding(.horizontal, 18).frame(minHeight: 44)
                .background(GXTheme.surface, in: RoundedRectangle(cornerRadius: 12))
                .accessibilityLabel("打开成人源管理页面")
        }.padding(24).frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder private var content: some View {
        switch mode {
        case .discover: discover
        case .search: search
        case .sources: sourceList
        case .manage: EmptyView()
        }
    }

    private var sourcePicker: some View {
        Menu {
            ForEach(sources) { source in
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
                        Button("重新加载") { Task { if let source = selectedSource { await model.load(source: source, category: model.selectedCategory) } } }
                            .foregroundStyle(GXTheme.gold).listRowBackground(GXTheme.surface)
                    } else if model.loading && model.items.isEmpty {
                        ProgressView().tint(GXTheme.gold).frame(maxWidth: .infinity).frame(minHeight: 42).listRowBackground(GXTheme.surface)
                    } else if model.items.isEmpty {
                        Text("当前分类暂时没有影片。").font(.caption).foregroundStyle(GXTheme.secondaryText).listRowBackground(GXTheme.surface)
                    } else if model.page < model.pageCount {
                        Button(model.loading ? "加载中…" : "加载更多") { loadMore() }
                            .foregroundStyle(GXTheme.gold).disabled(model.loading).listRowBackground(GXTheme.surface)
                    }
                }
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
                    TextField("", text: $searchText, prompt: Text("输入片名，在当前成人源内搜索").foregroundStyle(GXTheme.secondaryText))
                        .foregroundStyle(.white).autocorrectionDisabled().textInputAutocapitalization(.never)
                        .submitLabel(.search).onSubmit { runSearch() }
                    Button("搜索") { runSearch() }.foregroundStyle(GXTheme.gold).disabled(!canSearch)
                }.padding(.vertical, 7)
            }.listRowBackground(GXTheme.surface)
            Section { sourcePicker }.listRowBackground(GXTheme.surface)
            if searching {
                HStack(spacing: 8) { ProgressView().tint(GXTheme.gold); Text("正在搜索 \(selectedSource?.name ?? "当前成人源")…") }
                    .font(.caption).foregroundStyle(GXTheme.secondaryText).listRowBackground(GXTheme.surface)
            }
            if searchCompleted, searchResult.isEmpty, searchFailures.isEmpty, !searching, let source = selectedSource {
                Text("没有找到匹配的影片。\n查询仅对「\(source.name)」发起，点击搜索可重试。")
                    .font(.caption).foregroundStyle(GXTheme.secondaryText).listRowBackground(GXTheme.surface)
            }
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
        }.listStyle(.plain).scrollContentBackground(.hidden).scrollIndicators(.hidden)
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
        searchResult = []; searchFailures = []; searchCompleted = false; searching = true
        searchTask = Task {
            do {
                let found = try await PrivateCatalogClient(source: source).search(keyword: value, maximumPages: 1)
                guard !Task.isCancelled, generation == searchGeneration else { return }
                searchResult = found.filter { $0.sourceID == source.id && $0.name.localizedCaseInsensitiveContains(value) }
            } catch {
                guard !Task.isCancelled, generation == searchGeneration else { return }
                searchResult = []; searchFailures = [source.name]
            }
            if generation == searchGeneration { searching = false; searchCompleted = true }
        }
    }

    private var sourceList: some View {
        List {
            Section("已启用的成人源 · \(sources.count)") {
                ForEach(sources) { source in
                    Button { selectedSourceID = source.id; mode = .discover } label: {
                        HStack(spacing: 10) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(source.name).foregroundStyle(.white).lineLimit(1)
                                Text(source.host).font(.caption2).foregroundStyle(GXTheme.secondaryText).lineLimit(1)
                            }
                            Spacer()
                            Text(source.id == selectedSourceID ? "当前 · 浏览" : "浏览").font(.caption).foregroundStyle(GXTheme.gold)
                        }.contentShape(Rectangle()).frame(minHeight: 44)
                    }.buttonStyle(.plain).listRowBackground(GXTheme.surface)
                }
            }
            Section("已保存但未启用的源 · \(state.snapshot.sources.filter { !$0.isEnabled }.count)") {
                if state.snapshot.sources.allSatisfy(\.isEnabled) { Text("没有其他已安装的源。").font(.caption).foregroundStyle(GXTheme.secondaryText).listRowBackground(GXTheme.surface) }
                ForEach(state.snapshot.sources.filter { !$0.isEnabled }) { source in
                    HStack {
                        Text(source.name).font(.subheadline).foregroundStyle(.white)
                        Spacer()
                        Button("启用") { enableInstalled(source) }.font(.caption.weight(.semibold)).foregroundStyle(GXTheme.gold)
                    }.listRowBackground(GXTheme.surface)
                }
                Button("安装其他成人源") { mode = .manage }.foregroundStyle(GXTheme.gold).listRowBackground(GXTheme.surface)
            }
        }.listStyle(.plain).scrollContentBackground(.hidden).scrollIndicators(.hidden)
    }

    private func enableInstalled(_ source: VodSource) {
        var next = state.snapshot
        guard let index = next.sources.firstIndex(where: { $0.id == source.id }) else { return }
        next.sources[index].isEnabled = true
        guard PrivateCatalogStore(files: app.privateLibraryFiles).save(next) else { return }
        state.replaceSnapshot(next)
        state.enable(true, app: app)
        selectedSourceID = source.id
        mode = .discover
    }

    private func clearSearch() {
        searchTask?.cancel(); searchGeneration += 1; searching = false; searchCompleted = false; searchResult = []; searchFailures = []
        if searchCompleted { searchText = "" }
    }

    private func resetSelection() {
        selectedSourceID = sources.first?.id ?? ""
        let next = selectedSourceID
        clearSearch()
        Task { await loadSource(id: next) }
    }

    private func refreshDiscovery() async {
        if selectedSource == nil { selectedSourceID = sources.first?.id ?? "" }
        await loadSource(id: selectedSourceID)
    }

    private func loadSource(id: String) async {
        model.cancelLoads()
        model = PrivateCatalogPageModel(sourceID: id)
        guard let source = sources.first(where: { $0.id == id }) else { return }
        await model.load(source: source)
    }

    private func changeCategory(_ id: String) {
        guard id != model.selectedCategory, let source = selectedSource else { return }
        model.cancelLoads()
        Task { await model.load(source: source, category: id) }
    }

    private func loadMore() {
        guard let source = selectedSource else { return }
        Task { await model.loadMore(source: source) }
    }
}
