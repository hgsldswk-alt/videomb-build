
import SwiftUI
import UIKit

struct ShareCard: View {
    let title: String
    let subtitle: String
    let code: String?
    let qr: CGImage?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(L.t("home.title")).font(.system(size: 19, weight: .semibold)).foregroundStyle(Theme.accent)
            Text(title).font(.system(size: 31, weight: .bold, design: .rounded))
                .lineLimit(3).minimumScaleFactor(0.7)
            Text(subtitle).font(.system(size: 14)).foregroundStyle(Theme.muted)
                .lineLimit(4).minimumScaleFactor(0.8)
            Image("FilmPress").resizable().scaledToFit().frame(height: 170)
                .frame(maxWidth: .infinity).accessibilityHidden(true)
            Spacer(minLength: 0)
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 5) {
                    if let code { Text(code).font(.system(size: 13, weight: .semibold, design: .monospaced)) }
                    Text(L.t("rule.tags")).font(.system(size: 14, weight: .semibold)).foregroundStyle(Theme.accent)
                }
                Spacer(minLength: 0)
                if let qr {
                    Image(decorative: qr, scale: 1).interpolation(.none).resizable().scaledToFit()
                        .frame(width: 72, height: 72).accessibilityHidden(true)
                }
            }
        }
        .padding(23)
        .frame(width: 360, height: 480)
        .foregroundStyle(Theme.ink)
        .background(Theme.paper, in: RoundedRectangle(cornerRadius: 19))
        .overlay {
            RoundedRectangle(cornerRadius: 19)
                .strokeBorder(LinearGradient(colors: [Theme.accent, Theme.fog], startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 4)
        }
        .environment(\.dynamicTypeSize, .medium)
    }
}

struct RuleView: View {
    @ObservedObject var model: VideoModel
    @State private var copied = false

    init(model: VideoModel) {
        _model = ObservedObject(wrappedValue: model)
    }

    static var downloadQR: CGImage? {
        let id = Bundle.main.object(forInfoDictionaryKey: "APP_STORE_ID") as? String ?? ""
        guard let url = DownloadQR.url(appStoreID: id) else { return nil }
        return DownloadQR.image(for: url)
    }

    private var limit: SizeLimit { model.ruleLimit }
    private var title: String { L.f("rule.heading", limit.label) }

    var body: some View {
        let qr = Self.downloadQR
        let card = ShareCard(title: title, subtitle: L.t("rule.subtitle"), code: limit.code, qr: qr)
        VStack(spacing: 10) {
            GeometryReader { geometry in
                let scale = min(1, geometry.size.width / 360)
                card.scaleEffect(scale, anchor: .top)
                    .frame(maxWidth: .infinity, alignment: .center)
            }
            .aspectRatio(0.75, contentMode: .fit)
            .frame(maxWidth: 360)
            .accessibilityIdentifier("rule.card")
            ActionButton(title: copied ? "rule.copied" : "rule.copy", icon: "doc.on.doc", id: "rule.copy") {
                UIPasteboard.general.string = limit.code
                copied = true
            }
            ActionButton(title: qr == nil ? "rule.shareCode" : "rule.shareCard", icon: "square.and.arrow.up",
                         id: "rule.share", primary: true) {
                let text = title + "\n" + limit.code + "\n" + L.t("rule.tags")
                var items: [Any] = [text]
                if qr != nil {
                    let renderer = ImageRenderer(content: card)
                    renderer.scale = 3
                    if let image = renderer.uiImage { items.insert(image, at: 0) }
                }
                model.showShare(ShareRequest(items: items))
            }
        }
        .frame(maxWidth: .infinity)
    }
}
