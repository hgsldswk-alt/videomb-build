
import AVFoundation
import SwiftUI
import UIKit

struct ResultView: View {
    @ObservedObject var model: VideoModel
    let result: VideoResult
    let custom: () -> Void

    private var reduce: Int {
        Int((Double(result.saved) / Double(max(1, result.original.bytes)) * 100).rounded())
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            measurement
            if let output = model.url(result) {
                CompareView(result: result, output: output, original: model.original(result))
                    .id(result.id)
                if result.met { export }
                else {
                    Text(L.f("result.tooLarge", result.limit.label)).font(.footnote)
                    if model.original(result) != nil && model.canRetarget {
                        ActionButton(title: "work.larger", icon: "slider.horizontal.3", id: "result.changeLimit", action: custom)
                        ActionButton(title: "work.mute", icon: "speaker.slash", id: "result.mute") { model.retry(mute: true) }
                    }
                }
            } else {
                Text(L.t("result.expired")).font(.subheadline).foregroundStyle(Theme.muted)
            }
        }
    }

    private var measurement: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(result.name).font(.subheadline.bold()).lineLimit(2)
            HStack(alignment: .bottom, spacing: 10) {
                number("result.original", bytes: result.original.bytes)
                Image(systemName: "arrow.right").font(.subheadline).foregroundStyle(Theme.muted).padding(.bottom, 7)
                    .accessibilityHidden(true)
                number("result.product", bytes: result.output.bytes, accent: true)
            }
            ProgressView(value: min(1, Double(result.output.bytes) / Double(result.limit.bytes)))
                .tint(result.met ? Theme.accent : Theme.coral)
                .accessibilityLabel(L.t("result.measured"))
                .accessibilityValue(SizeLimit.display(result.output.bytes))
            HStack(alignment: .top) {
                Text(L.f("result.limit", result.limit.label))
                Spacer()
                Text(result.output.bytes > result.original.bytes ? L.t("result.larger") : L.f("result.reduced", reduce))
                    .multilineTextAlignment(.trailing)
            }
            Text(L.f("result.bytes", result.output.bytes, result.limit.bytes))
                .accessibilityIdentifier("result.bytes")
        }
        .font(.caption)
        .padding(14)
        .paperCard()
    }

    private func number(_ label: String, bytes: Int64, accent: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            if accent {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 4) {
                        Text(L.t(label)).fixedSize()
                        StatusPill(met: result.met)
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        Text(L.t(label))
                        StatusPill(met: result.met)
                    }
                }
            } else { Text(L.t(label)) }
            SizeText(size: SizeLimit.display(bytes), fontSize: 32, color: accent ? Theme.accent : Theme.ink)
                .accessibilityIdentifier(accent ? "result.outputSize" : "result.originalSize")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var export: some View {
        VStack(spacing: 8) {
            ActionButton(title: "export.save", icon: "square.and.arrow.down", id: "result.save", primary: true) {
                model.saveFiles([result])
            }
            ActionButton(title: "export.share", icon: "square.and.arrow.up", id: "result.share") {
                model.shareFiles([result])
            }
            Text(L.t("export.copy")).font(.caption).foregroundStyle(Theme.muted).multilineTextAlignment(.center)
            ActionButton(title: "rule.title", icon: "doc.text.image", id: "result.rule", compact: true) {
                model.openRule(from: .result)
            }
        }
    }
}

struct CompareView: View {
    let result: VideoResult
    let output: URL
    let original: URL?
    @State private var player = AVPlayer()
    @State private var source = false
    @State private var playing = false
    @State private var seconds = 0.0
    @State private var dragging = false
    @State private var seeking = false
    @State private var generation = 0
    @State private var poster = Launch.shots
    @State private var observer: Any?

    init(result: VideoResult, output: URL, original: URL?) {
        self.result = result
        self.output = output
        self.original = original
    }

    private var facts: VideoFacts { source ? result.original : result.output }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                SectionTitle(key: "preview.title")
                Spacer()
                Text(L.t(original == nil ? "preview.unavailable" : "preview.same"))
                    .font(.caption).foregroundStyle(Theme.muted).multilineTextAlignment(.trailing)
            }
            VStack(spacing: 0) {
                ZStack(alignment: .bottomTrailing) {
                    PlayerSurface(player: player).accessibilityHidden(true)
                    if poster {
                        GeometryReader { proxy in
                            Image("SamplePreview").resizable().scaledToFill()
                                .frame(width: proxy.size.width, height: proxy.size.height).clipped()
                        }
                        .accessibilityHidden(true)
                    }
                    Button {
                        poster = false
                        if playing { player.pause() }
                        else {
                            if seconds >= facts.duration - 0.08 {
                                seek(0)
                                seconds = 0
                            }
                            player.play()
                        }
                        playing.toggle()
                    } label: {
                        Image(systemName: playing ? "pause.fill" : "play.fill")
                            .frame(width: 48, height: 48).foregroundStyle(.white)
                            .background(Theme.accent.opacity(0.9), in: Circle())
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(L.t(playing ? "preview.pause" : "preview.play"))
                    .accessibilityIdentifier("preview.play")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .opacity(playing ? 0.75 : 1)
                    Text(time(seconds) + " / " + time(facts.duration)).monospacedDigit()
                        .font(.caption).padding(5).background(.black.opacity(0.72), in: RoundedRectangle(cornerRadius: 5))
                        .foregroundStyle(.white).padding(7)
                }
                .aspectRatio(2.03, contentMode: .fit)
                .background(.black)
                VStack(alignment: .leading, spacing: 6) {
                    Slider(value: $seconds, in: 0...max(0.1, facts.duration)) { editing in
                        dragging = editing
                        if !editing { poster = false; seek(seconds) }
                    }
                    .accessibilityLabel(L.t("preview.position"))
                    .accessibilityIdentifier("preview.seek")
                    HStack(spacing: 4) {
                        segment("result.original", selected: source, id: "preview.original") { change(to: true) }
                            .disabled(original == nil)
                        segment("result.product", selected: !source, id: "preview.product") { change(to: false) }
                    }
                    .padding(3).background(Theme.soft, in: RoundedRectangle(cornerRadius: 13))
                    Text((source ? (original?.pathExtension.uppercased() ?? "") : "MP4") + " · "
                         + facts.codec + " · \(facts.width) × \(facts.height) · "
                         + facts.fps.formatted(.number.precision(.fractionLength(0...2))) + " fps · " + facts.range)
                        .accessibilityIdentifier("preview.facts")
                    if result.original.range != "SDR" && result.output.range == "SDR" {
                        Text(L.t("preview.mapped"))
                    } else if result.output.range != "SDR" {
                        Text(L.f("preview.hdr", result.output.range))
                    }
                }
                .font(.caption).foregroundStyle(Theme.muted).padding(8)
            }
            .clipShape(RoundedRectangle(cornerRadius: 18))
            .paperCard()
        }
        .onAppear {
            player.replaceCurrentItem(with: AVPlayerItem(url: output))
            observer = player.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.2, preferredTimescale: 600),
                                                       queue: .main) { time in
                if !dragging && !seeking && time.seconds.isFinite {
                    seconds = min(max(0, time.seconds), facts.duration)
                    if seconds >= facts.duration - 0.08, player.rate == 0 { playing = false }
                }
            }
        }
        .onDisappear {
            generation += 1
            playing = false
            player.pause()
            if let observer { player.removeTimeObserver(observer) }
            observer = nil
            player.replaceCurrentItem(with: nil)
        }
    }

    private func segment(_ title: String, selected: Bool, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(L.t(title)).font(.subheadline.weight(.semibold))
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(selected ? .white : .clear, in: RoundedRectangle(cornerRadius: 10))
                .foregroundStyle(selected ? Theme.accent : Theme.muted)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier(id)
    }

    private func change(to originalSelected: Bool) {
        guard source != originalSelected, let url = originalSelected ? original : output else { return }
        let position = seconds
        player.pause()
        source = originalSelected
        player.replaceCurrentItem(with: AVPlayerItem(url: url))
        seek(position)
    }

    private func seek(_ value: Double) {
        generation += 1
        let revision = generation
        let position = CMTime(seconds: min(value, facts.duration), preferredTimescale: 600)
        seeking = true
        player.seek(to: position, toleranceBefore: .zero, toleranceAfter: .zero) { finished in
            Task { @MainActor in
                guard generation == revision else { return }
                seeking = false
                if finished && playing { player.play() }
            }
        }
    }

    private func time(_ value: Double) -> String {
        let value = Int(max(0, value))
        return String(format: "%d:%02d", value / 60, value % 60)
    }
}

private final class PlayerView: UIView {
    override class var layerClass: AnyClass { AVPlayerLayer.self }
}

private struct PlayerSurface: UIViewRepresentable {
    let player: AVPlayer

    func makeUIView(context: Context) -> PlayerView {
        let view = PlayerView()
        let layer = view.layer as? AVPlayerLayer
        layer?.videoGravity = .resizeAspect
        layer?.player = player
        return view
    }

    func updateUIView(_ view: PlayerView, context: Context) {
        (view.layer as? AVPlayerLayer)?.player = player
    }
}
