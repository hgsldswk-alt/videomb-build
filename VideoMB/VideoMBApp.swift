
import PhotosUI
import StoreKit
import SwiftUI
import UniformTypeIdentifiers

@main
struct VideoMBApp: App {
    var body: some Scene {
        WindowGroup { RootView() }
    }
}

@MainActor
struct RootView: View {
    @StateObject private var model = VideoModel()
    @Environment(\.requestReview) private var requestReview
    @Environment(\.scenePhase) private var scenePhase
    @State private var single: PhotosPickerItem?
    @State private var batch: [PhotosPickerItem] = []
    @State private var replacements: [PhotosPickerItem] = []
    @State private var files = false
    @State private var custom = false
    @State private var customValue = ""
    @State private var formError = false
    @State private var confirmClear = false
    @FocusState private var editing: Bool

    private var reviewReady: Bool {
        scenePhase == .active && model.screen == .home && !model.running && !model.saving && model.banner == nil
            && !model.sharesheetOpen && !files && !custom && model.exports.reviewPending
    }

    var body: some View {
        ZStack {
            Theme.paper.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    toolbar
                    if let message = model.banner { banner(message) }
                    content
                }
                .frame(maxWidth: 540)
                .padding(.horizontal, 16)
                .padding(.top, 7)
                .padding(.bottom, 24)
                .frame(maxWidth: .infinity)
            }
            .id(model.screen)
        }
        .foregroundStyle(Theme.ink)
        .tint(Theme.accent)
        .preferredColorScheme(.light)
        .disabled(model.saving)
        .fileImporter(isPresented: $files, allowedContentTypes: [.movie], allowsMultipleSelection: false) { result in
            switch result {
            case .success(let urls): model.start(urls.map(VideoModel.Input.file), batch: false)
            case .failure(let error):
                if (error as NSError).code != CocoaError.userCancelled.rawValue { model.banner = VideoIssue.cloud.message }
            }
        }
        .onChange(of: single) { _, item in
            if let item { model.start([.photo(item)], batch: false); single = nil }
        }
        .onChange(of: batch) { _, items in
            if !items.isEmpty { model.start(items.map(VideoModel.Input.photo), batch: true); batch = [] }
        }
        .onChange(of: replacements) { _, items in
            if !items.isEmpty { model.replaceMissing(items.map(VideoModel.Input.photo)); replacements = [] }
        }
        .sheet(isPresented: $custom) { NavigationStack { customForm } }
        .sheet(item: $model.share, onDismiss: { model.sharesheetOpen = false }) {
            ActivityView(request: $0).ignoresSafeArea()
        }
        .task(id: reviewReady) {
            guard reviewReady else { return }
            do { try await Task.sleep(for: .milliseconds(800)) } catch { return }
            if reviewReady { model.reviewIfEligible { requestReview() } }
        }
    }

    private var toolbar: some View {
        HStack(spacing: 9) {
            if model.screen != .home && !(model.screen == .work && model.running) {
                ToolButton(label: "nav.back", icon: "chevron.left", id: "nav.back") { model.back() }
            }
            Text(L.t(heading)).font(.title2.bold()).accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("screen." + heading)
            Spacer()
            if model.screen == .home {
                ToolButton(label: "settings.title", icon: "slider.horizontal.3", id: "home.settings") {
                    model.screen = .settings
                }
            }
        }
        .frame(minHeight: 44)
    }

    private var heading: String {
        switch model.screen {
        case .home: return "home.title"
        case .work: return "work.title"
        case .result: return model.focused?.met == true ? "result.title" : "result.over"
        case .batch: return "batch.title"
        case .settings: return "settings.title"
        case .rule: return "rule.title"
        }
    }

    @ViewBuilder private var content: some View {
        switch model.screen {
        case .home: home
        case .work: work
        case .result:
            if let result = model.focused {
                ResultView(model: model, result: result, custom: showCustom)
            }
        case .batch: batchResults
        case .settings:
            PanelView(model: model, confirmClear: $confirmClear) { requestReview() }
        case .rule: RuleView(model: model)
        }
    }

    private func banner(_ message: String) -> some View {
        HStack(spacing: 8) {
            Text(message).font(.footnote).frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityIdentifier("feedback.message")
            ToolButton(label: "nav.close", icon: "xmark", id: "feedback.dismiss") { model.banner = nil }
        }
        .padding(.leading, 12)
        .background(Theme.soft, in: RoundedRectangle(cornerRadius: 14))
    }

    private var home: some View {
        VStack(alignment: .leading, spacing: 20) {
            VStack(spacing: 10) {
                hero
                VStack(spacing: 8) {
                    photoButton
                    HStack(spacing: 8) {
                        ActionButton(title: "home.files", icon: "folder", id: "home.files", compact: true) { files = true }
                        batchButton
                    }
                }
            }
            targets
            recents
            Label(L.t("home.privacy"), systemImage: "checkmark.shield")
                .font(.caption)
                .foregroundStyle(Theme.muted)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
        }
    }

    private var hero: some View {
        HStack(spacing: 6) {
            VStack(alignment: .leading, spacing: 5) {
                Text(model.preferences.currentRuleName.isEmpty ? L.t("home.limit") : model.preferences.currentRuleName)
                    .font(.subheadline.weight(.semibold)).foregroundStyle(.white.opacity(0.92))
                SizeText(size: model.current.label, fontSize: 56, color: .white)
                    .accessibilityIdentifier("home.currentLimit")
                Text(L.t("home.automatic")).font(.caption).foregroundStyle(.white.opacity(0.92))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Image("FilmPress")
                .resizable().scaledToFit().frame(width: 110, height: 102)
                .frame(width: 136, height: 121)
                .background(LinearGradient(colors: [Color(red: 237 / 255, green: 242 / 255, blue: 1),
                                                     Color(red: 202 / 255, green: 213 / 255, blue: 251 / 255)],
                                           startPoint: .topLeading, endPoint: .bottomTrailing),
                            in: RoundedRectangle(cornerRadius: 18))
                .overlay { RoundedRectangle(cornerRadius: 18).strokeBorder(.white.opacity(0.44), lineWidth: 1) }
                .accessibilityHidden(true)
        }
        .padding(17)
        .frame(minHeight: 156)
        .background(LinearGradient(colors: [Theme.indigoDark, Theme.accent, Theme.indigoLight],
                                   startPoint: .leading, endPoint: .trailing),
                    in: RoundedRectangle(cornerRadius: 20))
        .shadow(color: Theme.ink.opacity(0.07), radius: 12, x: 0, y: 4)
    }

    @ViewBuilder private var photoButton: some View {
        if Launch.seeded {
            ActionButton(title: "home.pick", icon: "video", id: "home.pick", primary: true) {
                model.start([.fixture(1)], batch: false)
            }
        } else {
            PhotosPicker(selection: $single, matching: .videos, preferredItemEncoding: .current, photoLibrary: .shared()) {
                ActionLabel(title: L.t("home.pick"), icon: "video", primary: true)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("home.pick")
        }
    }

    @ViewBuilder private var batchButton: some View {
        if Launch.seeded {
            ActionButton(title: "home.batch", icon: "rectangle.on.rectangle", id: "home.batch", compact: true) {
                model.start(Launch.shots ? [.fixture(2), .fixture(3), .fixture(-1)] : [.fixture(2), .fixture(3)], batch: true)
            }
        } else {
            PhotosPicker(selection: $batch, maxSelectionCount: SizeLimit.batchLimit, selectionBehavior: .ordered,
                         matching: .videos, preferredItemEncoding: .current, photoLibrary: .shared()) {
                ActionLabel(title: L.t("home.batch"), icon: "rectangle.on.rectangle", compact: true)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("home.batch")
        }
    }

    private var targets: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionTitle(key: "home.targets")
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible())], spacing: 8) {
                tile(10, subtitle: "preset.discord", icon: "bubble.left.and.bubble.right", color: Theme.fog.opacity(0.26))
                tile(25, subtitle: "preset.email", icon: "envelope", color: Theme.peach)
                tile(16, subtitle: "preset.whatsapp", icon: "bubble.left", color: Theme.mint.opacity(0.28))
                tile(50, subtitle: "preset.forms", icon: "doc.text", color: Theme.peach.opacity(0.6))
                tile(100, subtitle: "preset.large", icon: "externaldrive", color: Theme.fog.opacity(0.18))
                tile(nil, subtitle: "preset.input", icon: "slider.horizontal.3", color: Theme.soft)
            }
        }
    }

    private func tile(_ number: Int64?, subtitle: String, icon: String, color: Color) -> some View {
        let limit = number.flatMap { SizeLimit(validated: $0 * 1_000_000) }
        let selected = limit == model.current || (limit == nil && !SizeLimit.presets.contains(model.current.bytes))
        return Button {
            if let limit { model.setTarget(limit) } else { showCustom() }
        } label: {
            HStack(spacing: 7) {
                Well(icon: icon, color: color)
                VStack(alignment: .leading, spacing: 3) {
                    if let limit { SizeText(size: limit.label, fontSize: 20, unitScale: 0.7) }
                    else { Text(L.t("preset.custom")).font(.subheadline.bold()) }
                    Text(L.t(subtitle)).font(.caption2).foregroundStyle(Theme.muted)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.vertical, 7).padding(.leading, 7).padding(.trailing, selected ? 18 : 7)
            .frame(minHeight: 68)
            .background(selected ? Theme.selected : .white, in: RoundedRectangle(cornerRadius: 18))
            .shadow(color: Theme.ink.opacity(selected ? 0 : 0.07), radius: 12, x: 0, y: 4)
            .overlay {
                RoundedRectangle(cornerRadius: 18).strokeBorder(selected ? Theme.coral : .clear, lineWidth: 1.5)
            }
            .overlay(alignment: .topTrailing) {
                if selected {
                    Image(systemName: "checkmark")
                        .font(.system(size: 8, weight: .bold)).foregroundStyle(Theme.ink)
                        .frame(width: 15, height: 15).background(Theme.coral, in: Circle())
                        .padding(5).accessibilityHidden(true)
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: 18))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("target." + (number.map { String($0) } ?? "custom"))
    }

    private var recents: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionTitle(key: "home.recent")
            if model.recent.isEmpty {
                VStack(spacing: 8) {
                    Image("FilmFlight").resizable().scaledToFit().frame(width: 180, height: 78)
                        .accessibilityHidden(true)
                    Text(L.t("home.empty")).font(.caption).foregroundStyle(Theme.muted)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity).padding(13).paperCard()
                .accessibilityIdentifier("home.empty")
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(model.recent.prefix(3))) { result in
                        row(result, from: .home)
                        if result.id != model.recent.prefix(3).last?.id { Divider().padding(.horizontal, 10) }
                    }
                }
                .paperCard()
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("home.recent")
            }
        }
    }

    private func row(_ result: VideoResult, from: VideoModel.Screen) -> some View {
        Button {
            model.open(result, from: from)
        } label: {
            HStack(spacing: 8) {
                Well(icon: "video", color: Theme.fog.opacity(0.23))
                VStack(alignment: .leading, spacing: 3) {
                    Text(result.name).font(.subheadline.weight(.semibold)).lineLimit(1)
                    Text(SizeLimit.display(result.original.bytes) + " → " + SizeLimit.display(result.output.bytes))
                        .font(.caption).foregroundStyle(Theme.muted)
                    if from == .home && result.limit != model.current {
                        Text(L.f("result.limit", result.limit.label)).font(.caption2).foregroundStyle(Theme.muted)
                    }
                }
                Spacer(minLength: 0)
                StatusPill(met: result.met, available: result.available)
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(Theme.muted)
            }
            .padding(9)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(from == .home ? "home.record" : "batch.item")
    }

    private var work: some View {
        VStack(alignment: .leading, spacing: 13) {
            if model.running {
                Label(model.stage.title, systemImage: "film.stack").font(.title3.bold())
                    .accessibilityIdentifier("work.stage")
                ProgressView(value: model.progress).tint(Theme.accent).accessibilityIdentifier("work.progress")
                if let session = model.session, session.batch {
                    Text(L.f("work.position", model.position, session.items.count)).font(.subheadline)
                    let failed = session.items.filter { $0.issue != nil || $0.result?.met == false }.count
                    Text(L.f("work.counts", model.ready.count, failed)).font(.caption).foregroundStyle(Theme.muted)
                }
                ActionButton(title: model.stopping ? "work.stopping" : "work.cancel", icon: "xmark", id: "work.cancel") {
                    model.cancel()
                }.disabled(model.stopping)
                if model.session?.batch == true {
                    ActionButton(title: "work.skip", icon: "forward.end", id: "work.skip") { model.skip() }
                        .disabled(model.stopping)
                } else if model.canRetarget {
                    targets.disabled(model.stopping)
                }
            } else {
                Text((model.issue ?? .interrupted).message).font(.headline)
                ActionButton(title: "work.retry", icon: "arrow.clockwise", id: "work.retry", primary: true) { model.retry() }
                if model.issue == .budget {
                    ActionButton(title: "work.mute", icon: "speaker.slash", id: "work.mute") { model.retry(mute: true) }
                    ActionButton(title: "preset.custom", icon: "slider.horizontal.3", id: "work.limit", action: showCustom)
                }
                if model.issue == .hdr || model.issue == .encode {
                    ActionButton(title: "work.compatible", icon: "film", id: "work.compatible") { model.retry(compatible: true) }
                }
                photoButton
                ActionButton(title: "home.files", icon: "folder", id: "home.files") { files = true }
            }
        }
        .padding(14).paperCard()
    }

    private var batchResults: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let session = model.session {
                Text(L.f("work.counts", model.ready.count, model.failures)).font(.subheadline)
                VStack(spacing: 0) {
                    ForEach(session.items) { item in
                        if let result = item.result { row(result, from: .batch) }
                        else {
                            HStack(spacing: 9) {
                                Well(icon: "exclamationmark", color: Theme.peach)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(item.name).font(.subheadline.bold())
                                    Text((item.issue ?? .interrupted).message).font(.caption).foregroundStyle(Theme.muted)
                                }
                                Spacer()
                            }
                            .padding(9).accessibilityIdentifier("batch.failure")
                        }
                        if item.id != session.items.last?.id { Divider().padding(.horizontal, 9) }
                    }
                }
                .paperCard()
                ActionButton(title: "batch.save", icon: "square.and.arrow.down", id: "batch.save", primary: true) {
                    model.saveFiles(model.ready)
                }.disabled(model.ready.isEmpty)
                ActionButton(title: "batch.share", icon: "square.and.arrow.up", id: "batch.share") {
                    model.shareFiles(model.ready)
                }.disabled(model.ready.isEmpty)
                if model.failures > 0 {
                    ActionButton(title: "batch.retry", icon: "arrow.clockwise", id: "batch.retry") { model.retry() }
                    ActionButton(title: "work.compatible", icon: "film", id: "batch.compatible") {
                        model.retry(compatible: true)
                    }
                    if model.missingCount > 0 && !Launch.seeded {
                        PhotosPicker(selection: $replacements, maxSelectionCount: model.missingCount, selectionBehavior: .ordered,
                                     matching: .videos, preferredItemEncoding: .current, photoLibrary: .shared()) {
                            ActionLabel(title: L.t("batch.reselect"), icon: "video")
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("batch.reselect")
                    }
                }
            }
        }
    }

    private func showCustom() {
        customValue = model.current.value.formatted(.number.grouping(.never).precision(.fractionLength(0...2)))
        formError = false
        custom = true
    }

    private var customForm: some View {
        VStack(alignment: .leading, spacing: 14) {
            SectionTitle(key: "preset.custom")
            Text(L.t("preset.range")).font(.subheadline).foregroundStyle(Theme.muted)
            TextField(L.t("home.limit"), text: $customValue)
                .keyboardType(Launch.seeded ? .asciiCapable : .decimalPad)
                .focused($editing)
                .textFieldStyle(.roundedBorder)
                .submitLabel(.done)
                .onSubmit(applyCustom)
                .accessibilityIdentifier("custom.value")
            if formError { Text(L.t("preset.invalid")).font(.caption) }
            ActionButton(title: "nav.done", icon: "checkmark", id: "custom.done", primary: true, action: applyCustom)
            ActionButton(title: "nav.close", icon: "xmark", id: "custom.cancel") { custom = false }
            Spacer(minLength: 0)
        }
        .padding(20)
        .background(Theme.paper)
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button(L.t("nav.done"), action: applyCustom).accessibilityIdentifier("custom.keyboardDone")
            }
        }
        .onAppear { if !Launch.seeded { editing = true } }
    }

    private func applyCustom() {
        guard let limit = SizeLimit.parse(customValue) else { formError = true; return }
        custom = false
        model.setTarget(limit)
    }
}
