import SwiftUI

struct ModelList: View {
    let studio: Studio
    let harness: Harness
    let providerID: UUID?
    let selected: [String]
    let multiple: Bool
    var workflowDefault: String? = nil
    var searchRequest = 0
    let choose: (CatalogModel) -> Void

    @State private var query = ""
    @State private var selectedOnly = false
    @State private var cursor: String?
    @FocusState private var searching: Bool

    private var key: ModelCatalog.Key {
        ModelCatalog.Key(harness: harness, providerID: providerID, revision: studio.profiles.revision, runtime: studio.library.settings)
    }

    var body: some View {
        let state = studio.modelCatalog.state(for: key)
        let missing = providerID.map { id in !studio.profiles[harness].providers.contains { $0.id == id } } ?? false
        let catalog = choices(state)
        let models = missing ? [] : catalog.models
        let search = query.trimmed
        let canFilter = multiple && !selected.isEmpty && (models.count > 3 || selectedOnly)
        let checked = Set(selected)
        let filtered = models.filter { model in
            if canFilter && selectedOnly && !checked.contains(model.id) { return false }
            return search.isEmpty || model.title.localizedCaseInsensitiveContains(search) || model.id.localizedCaseInsensitiveContains(search)
        }

        let candidate = current(in: filtered)

        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(Palette.muted)
                    .accessibilityHidden(true)
                TextField("Rechercher un modèle", text: $query)
                    .textFieldStyle(.plain)
                    .focused($searching)
                    .onChange(of: query) { cursor = nil }
                    .onSubmit { if let model = current(in: filtered) { choose(model) } }
                    .onKeyPress(.downArrow) { move(1, from: candidate, in: filtered) }
                    .onKeyPress(.upArrow) { move(-1, from: candidate, in: filtered) }
                    .localizedAccessibilityLabel("Rechercher un modèle")
                    .localizedAccessibilityHint("Utilise les flèches puis Entrée pour choisir un modèle.")
                    .feedbackTarget(target("search"))
                if !query.isEmpty {
                    StudioIconButton(icon: "xmark.circle.fill", label: "Effacer la recherche") { query = "" }
                        .feedbackTarget(target("clear"))
                }
                if canFilter {
                    Button { selectedOnly.toggle() } label: {
                        Label(AppLocalization.text("model.allowedCount", params: ["count": AppLocalization.number(selected.count)]), systemImage: "line.3.horizontal.decrease.circle")
                            .font(.system(size: 11, weight: .medium))
                            .padding(.horizontal, 8).frame(height: 28)
                    }
                    .buttonStyle(StudioPlainButton(selected: selectedOnly))
                    .accessibilityAddTraits(selectedOnly ? .isSelected : [])
                    .help(AppLocalization.text(selectedOnly ? "Afficher tous les modèles" : "Afficher uniquement les modèles autorisés"))
                    .feedbackTarget(target("selected"))
                }
                if case .loading? = state {
                    ProgressView().controlSize(.small).frame(width: 32, height: 32)
                        .localizedAccessibilityLabel("Chargement du catalogue")
                } else {
                    StudioIconButton(icon: "arrow.clockwise", label: "Actualiser le catalogue") { refresh(reload: true) }
                        .feedbackTarget(target("refresh"))
                }
            }
            .disabled(missing)
            .font(.system(size: 13))
            .padding(.leading, 10)
            .background(Palette.background, in: RoundedRectangle(cornerRadius: 8))
            .overlay {
                if searching {
                    RoundedRectangle(cornerRadius: 8).strokeBorder(Palette.accent).allowsHitTesting(false)
                }
            }

            if missing {
                Text("Choisis une connexion disponible pour accéder à ses modèles.")
                    .font(.system(size: 12)).foregroundStyle(Palette.amber)
                    .feedbackTarget(target("missing"))
            } else if case let .failed(error)? = state {
                HStack(spacing: 9) {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Palette.amber)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Catalogue indisponible").font(.system(size: 12, weight: .semibold))
                        let detail = Text(error.displayMessage).font(.system(size: 11)).foregroundStyle(Palette.muted)
                            .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                        ViewThatFits(in: .vertical) {
                            detail
                            ScrollView { detail.padding(.trailing, 8) }
                                .scrollIndicatorsFlash(onAppear: true)
                        }
                        .frame(maxHeight: multiple ? 48 : 72, alignment: .topLeading)
                        .fixedSize(horizontal: false, vertical: true)
                        .help(error.displayMessage)
                    }
                    Spacer(minLength: 0)
                    Button("Réessayer") { refresh(reload: true) }
                        .buttonStyle(StudioButton())
                        .feedbackTarget(target("retry"))
                }
                .padding(9).frame(maxWidth: .infinity, alignment: .leading)
                .background(Palette.amber.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
            }

            if !filtered.isEmpty {
                let listHeight = filtered.reduce(CGFloat.zero) { $0 + ($1.title == $1.id ? 36 : 49) }
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 4) {
                            ForEach(filtered) { model in
                                row(model, focused: searching && candidate?.id == model.id,
                                    unlisted: catalog.unlisted.contains(model.id))
                            }
                        }
                        .padding(.trailing, 4)
                    }
                    .id(search)
                    .onChange(of: candidate?.id) {
                        if let candidate { proxy.scrollTo(candidate.id) }
                    }
                    .onChange(of: state, initial: true) {
                        if !multiple, case .loaded? = state, search.isEmpty, let id = selected.first {
                            proxy.scrollTo(id, anchor: .center)
                        }
                    }
                }
                .id(key)
                // The sheet reserves the remaining height. The Builder popover sizes itself to its short list.
                .frame(height: multiple ? nil : min(listHeight, 240))
            } else if case .loaded? = state {
                HStack(spacing: 8) {
                    Text(AppLocalization.text(search.isEmpty ? "Aucun modèle disponible pour cette connexion." : "Aucun modèle trouvé."))
                        .font(.system(size: 13)).foregroundStyle(Palette.muted)
                    if !search.isEmpty {
                        Button("Tout afficher") { resetFilters() }
                            .buttonStyle(StudioButton())
                            .feedbackTarget(target("all"))
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 4)
            }
            if multiple && filtered.isEmpty { Spacer(minLength: 0) }
        }
        .task(id: key) { if !missing { refresh() } }
        .onChange(of: key) { resetFilters() }
        .onChange(of: selected.isEmpty) { if selected.isEmpty { selectedOnly = false } }
        .onChange(of: searchRequest) {
            resetFilters()
            searching = true
        }
    }

    private func current(in models: [CatalogModel]) -> CatalogModel? {
        models.first { $0.id == cursor } ?? (query.trimmed.isEmpty ? nil : models.first)
    }

    private func move(_ direction: Int, from model: CatalogModel?, in models: [CatalogModel]) -> KeyPress.Result {
        guard !models.isEmpty else { return .ignored }
        let index = models.firstIndex { $0.id == model?.id } ?? (direction > 0 ? -1 : models.count)
        cursor = models[min(models.count - 1, max(0, index + direction))].id
        return .handled
    }

    private func resetFilters() {
        cursor = nil
        query = ""
        selectedOnly = false
    }

    private func row(_ model: CatalogModel, focused: Bool, unlisted: Bool) -> some View {
        let checked = selected.contains(model.id)
        let symbol = multiple ? (checked ? "checkmark.square.fill" : "square") : (checked ? "checkmark.circle.fill" : "circle")
        return Button {
            // A click commits the row. Return must not also toggle the search result.
            searching = false
            cursor = nil
            choose(model)
        } label: {
            HStack(spacing: 9) {
                Image(systemName: symbol)
                    .font(.system(size: 14))
                    .foregroundStyle(checked ? Palette.accent : Palette.muted)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(model.title).font(.system(size: 13, weight: checked ? .semibold : .medium))
                        .lineLimit(1).truncationMode(.middle).foregroundStyle(Palette.ink)
                    if model.title != model.id {
                        Text(model.id).font(.system(size: 11, design: .monospaced)).foregroundStyle(Palette.muted)
                            .lineLimit(1).truncationMode(.middle)
                    }
                }
                Spacer(minLength: 0)
                if unlisted {
                    Label("Hors catalogue", systemImage: "exclamationmark.triangle")
                        .font(.system(size: 11, weight: .medium)).foregroundStyle(Palette.amber)
                        .fixedSize()
                        .localizedHelp("Modèle enregistré, absent du dernier catalogue de cette connexion.")
                        .feedbackTarget(target("unlisted") + "." + model.id)
                }
                if model.id == workflowDefault {
                    Text("Par défaut")
                        .font(.system(size: 11, weight: .medium)).foregroundStyle(Palette.accent)
                        .fixedSize()
                        .localizedAccessibilityLabel("Modèle par défaut pour ce workflow")
                }
            }
            .padding(.horizontal, 10).padding(.vertical, 6)
            .frame(maxWidth: .infinity, minHeight: 32, alignment: .leading)
        }
        .buttonStyle(StudioPlainButton(selected: checked))
        .overlay {
            if focused {
                RoundedRectangle(cornerRadius: 8).strokeBorder(Palette.accent).allowsHitTesting(false)
            }
        }
        .feedbackTarget("\(multiple ? "workflow.model" : "builder.model.option").\(model.id)")
        .help(model.id)
        .accessibilityAddTraits(checked ? .isSelected : [])
    }

    private func target(_ action: String) -> String {
        "\(multiple ? "workflow" : "builder").catalog.\(action)"
    }

    private func choices(_ state: ModelCatalog.State?) -> (models: [CatalogModel], unlisted: Set<String>) {
        guard case let .loaded(listed)? = state else {
            return (selected.map { CatalogModel(id: $0) }, [])
        }
        let available = Set(listed.map(\.id))
        // A saved model can still work even when the provider no longer advertises it.
        let unlisted = selected.filter { !available.contains($0) }
        return (unlisted.map { CatalogModel(id: $0) } + listed, Set(unlisted))
    }

    private func refresh(reload: Bool = false) {
        studio.modelCatalog.load(key, runtime: studio.runtime, profiles: studio.profiles, reload: reload)
    }
}

enum ConnectionSelection: Equatable {
    case automatic
    case local
    case profile(UUID)

    init(providerID: UUID?) {
        self = providerID.map(Self.profile) ?? .local
    }
}

extension HarnessProfile {
    /// Keep the local session and profiles with identical display names distinct in native menus.
    func connectionTitles(for harness: Harness) -> [UUID: String] {
        let names = providers.map { provider in
            let name = provider.name.trimmed
            let identifier = provider.identifier.trimmed
            return name.isEmpty ? (identifier.isEmpty ? AppLocalization.text("model.unnamedProfile") : identifier) : name
        }
        let groups = Dictionary(grouping: names, by: { $0.lowercased() })
        let session = AppLocalization.text("model.localSession", params: ["harness": harness.title])
        let removed = AppLocalization.text("Connexion retirée")
        var used = Set([session, removed].map { $0.lowercased() })
        var titles: [UUID: String] = [:]
        for (provider, name) in zip(providers, names) {
            var title = name
            if groups[name.lowercased()]?.count != 1 || used.contains(name.lowercased()) {
                let identifier = provider.identifier.trimmed
                let host = URLComponents(string: provider.baseURL.trimmed)?.host
                let detail = !identifier.isEmpty && identifier != name ? identifier : host ?? AppLocalization.text("Profil")
                title = "\(name) · \(detail)"
            }
            let base = title
            var index = 1
            while !used.insert(title.lowercased()).inserted {
                index += 1
                title = "\(base) \(index)"
            }
            titles[provider.id] = title
        }
        return titles
    }
}

struct ConnectionPicker: View {
    let profiles: HarnessProfiles
    let harness: Harness
    @Binding var providerID: UUID?
    var editing = false

    var body: some View {
        let profile = profiles[harness]
        let titles = profile.connectionTitles(for: harness)
        let session = AppLocalization.text("model.localSession", params: ["harness": harness.title])
        let removed = AppLocalization.text("Connexion retirée")
        Picker(AppLocalization.text(editing ? "Profil" : "Connexion"), selection: $providerID) {
            Text(session).tag(UUID?.none)
            ForEach(profile.providers) { provider in
                Text(titles[provider.id] ?? provider.name).tag(Optional(provider.id))
            }
            if let providerID, titles[providerID] == nil {
                Text(removed).tag(Optional(providerID))
            }
        }
        .lineLimit(1)
        .truncationMode(.middle)
        .help(providerID.map { titles[$0] ?? removed } ?? session)
        .studioControlLabel(AppLocalization.text(editing ? "model.profileFor" : "model.connectionTo", params: ["harness": harness.title]))
        .feedbackTarget(editing ? "connections.profile" : "connection.\(harness.rawValue)")
    }
}
