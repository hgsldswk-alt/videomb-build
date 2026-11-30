
import SwiftUI

struct PanelView: View {
    @ObservedObject var model: VideoModel
    @Binding var confirmClear: Bool
    let review: () -> Void
    @State private var code = ""
    @State private var pending: SizeLimit?
    @State private var invalid = false
    @State private var name = ""
    @State private var naming = false

    init(model: VideoModel, confirmClear: Binding<Bool>, review: @escaping () -> Void) {
        _model = ObservedObject(wrappedValue: model)
        _confirmClear = confirmClear
        self.review = review
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            settingsCard("settings.encoding") {
                Toggle(L.t("settings.compatible"), isOn: Binding(
                    get: { model.preferences.policy.compatibility },
                    set: { on in
                        var policy = model.preferences.policy
                        policy.compatibility = on
                        if on { policy.preserveHDR = false }
                        model.updatePolicy(policy)
                    }
                )).accessibilityIdentifier("settings.compatible")
                Toggle(L.t("settings.hdr"), isOn: Binding(
                    get: { model.preferences.policy.preserveHDR },
                    set: { on in
                        var policy = model.preferences.policy
                        policy.preserveHDR = on
                        model.updatePolicy(policy)
                    }
                ))
                .disabled(model.preferences.policy.compatibility)
                .accessibilityIdentifier("settings.hdr")
                Toggle(L.t("settings.mute"), isOn: Binding(
                    get: { model.preferences.policy.mute },
                    set: { on in
                        var policy = model.preferences.policy
                        policy.mute = on
                        model.updatePolicy(policy)
                    }
                )).accessibilityIdentifier("settings.mute")
                Text(L.t("settings.encodingInfo")).font(.footnote).foregroundStyle(Theme.muted)
                Text(L.t("settings.units")).font(.footnote).foregroundStyle(Theme.muted)
            }
            settingsCard("settings.rules") {
                TextField(L.t("code.placeholder"), text: $code)
                    .textFieldStyle(.roundedBorder)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .accessibilityIdentifier("code.field")
                    .onChange(of: code) { _, _ in pending = nil; invalid = false }
                ActionButton(title: "code.preview", icon: "doc.on.clipboard", id: "code.preview") {
                    pending = SizeLimit.decode(code.trimmingCharacters(in: .whitespacesAndNewlines))
                    invalid = pending == nil
                }
                if invalid { Text(L.t("code.invalid")).font(.footnote).accessibilityIdentifier("code.invalid") }
                if let pending {
                    Text(L.f("code.limit", pending.label)).font(.headline).accessibilityIdentifier("code.pending")
                    ActionButton(title: "code.apply", icon: "checkmark", id: "code.apply", primary: true) {
                        model.setTarget(pending)
                        self.pending = nil
                        code = ""
                    }
                }
                ActionButton(title: "rule.title", icon: "doc.text.image", id: "settings.shareRule") {
                    model.openRule(from: .settings)
                }
                if naming {
                    TextField(L.t("settings.ruleName"), text: $name).textFieldStyle(.roundedBorder)
                        .accessibilityIdentifier("settings.ruleName")
                    ActionButton(title: "nav.done", icon: "checkmark", id: "settings.saveRule") {
                        model.nameRule(name)
                        naming = false
                    }
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                } else {
                    ActionButton(title: "settings.nameRule", icon: "tag", id: "settings.nameRule") {
                        name = model.preferences.currentRuleName
                        naming = true
                    }
                }
                ForEach(model.preferences.rules) { rule in
                    HStack {
                        Button {
                            model.setTarget(rule.limit, name: rule.name)
                        } label: {
                            Label(rule.name + " · " + rule.limit.label, systemImage: "tag")
                                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("settings.rule")
                        ToolButton(label: "settings.deleteRule", icon: "trash", id: "settings.deleteRule") {
                            model.deleteRule(rule)
                        }
                    }
                }
            }
            if !model.exports.reached.isEmpty {
                settingsCard("milestone.title") {
                    let total = (Decimal(model.exports.total) / 1_000_000_000)
                        .formatted(.number.precision(.fractionLength(2)))
                    Text(L.f("milestone.total", total)).font(.title3.bold())
                    Text(L.t("milestone.note")).font(.footnote).foregroundStyle(Theme.muted)
                    ForEach(model.exports.reached.sorted(by: >), id: \.self) { milestone in
                        let label = L.f("milestone.amount", milestone / 1_000_000_000)
                        Button { shareMilestone(milestone) } label: {
                            ActionLabel(title: label, icon: "square.and.arrow.up", compact: true)
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("milestone.share.\(milestone)")
                    }
                }
            }
            settingsCard("settings.records") {
                Text(L.t("settings.retention")).font(.footnote).foregroundStyle(Theme.muted)
                if confirmClear {
                    Text(L.t("settings.confirmClear")).font(.footnote)
                    ActionButton(title: "settings.clear", icon: "trash", id: "settings.confirmClear") {
                        model.clearHistory()
                        confirmClear = false
                    }
                    ActionButton(title: "nav.close", icon: "xmark", id: "settings.cancelClear") { confirmClear = false }
                } else {
                    ActionButton(title: "settings.clear", icon: "trash", id: "settings.clear") { confirmClear = true }
                }
            }
            settingsCard("settings.privacy") {
                Text(L.t("settings.privacyText")).font(.footnote).foregroundStyle(Theme.muted)
                ActionButton(title: "settings.review", icon: "star", id: "settings.review", action: review)
                let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
                let feedbackAddress: URLComponents? = {
                    var components = URLComponents(string: "mailto:2522855586@qq.com")
                    components?.queryItems = [URLQueryItem(name: "subject", value: "Video Compress \(version) Feedback")]
                    return components
                }()
                if let feedbackAddress, let feedbackURL = feedbackAddress.url {
                    let email = feedbackAddress.path
                    Link(destination: feedbackURL) {
                        HStack(spacing: 10) {
                            Image(systemName: "envelope").accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(L.t("settings.feedback")).font(.subheadline.weight(.semibold))
                                Text(email).font(.caption).foregroundStyle(Theme.muted)
                            }
                        }
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("settings.feedback")
                }
            }
        }
    }

    private func settingsCard<Content: View>(_ key: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle(key: key)
            content()
        }
        .padding(13).frame(maxWidth: .infinity, alignment: .leading).paperCard()
    }

    private func shareMilestone(_ value: Int64) {
        let title = L.f("milestone.amount", value / 1_000_000_000)
        let tile = ShareCard(title: title, subtitle: L.t("milestone.note"), code: nil, qr: RuleView.downloadQR)
        let renderer = ImageRenderer(content: tile)
        renderer.scale = 3
        if let image = renderer.uiImage { model.showShare(ShareRequest(items: [image, title])) }
    }
}
