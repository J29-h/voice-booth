import SwiftUI

struct VoiceFXSheet: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var player: Player
    @Environment(\.dismiss) private var dismiss
    let characterID: UUID
    @State private var fx = VoiceFX()

    private let previewID = "fx-sheet-preview"

    var body: some View {
        let name = model.character(characterID)?.name ?? "Character"
        let take = previewTake()
        SheetFrame(title: "VOICE FX · \(name.uppercased())") {
            Text("Pick a voice, then fine-tune. Your recordings are never changed — effects are added when you preview and export.")
                .font(.callout).foregroundStyle(.white.opacity(0.75))
                .fixedSize(horizontal: false, vertical: true)

            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 4), spacing: 10) {
                ForEach(VoiceFX.presets) { p in
                    let on = fx.preset == p.name
                    Button { fx = p.fx } label: {
                        VStack(spacing: 4) {
                            Image(systemName: p.icon).font(.system(size: 18, weight: .bold))
                            Text(p.name.uppercased()).font(Theme.title(14))
                            Text(p.blurb).font(.system(size: 10)).lineLimit(1).opacity(0.7)
                        }
                        .foregroundStyle(on ? .white : Theme.ink)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .inkCard(on ? Theme.pink : Theme.paper, radius: 8, offset: on ? 2 : 4, line: 2)
                    }
                    .buttonStyle(.plain)
                }
            }

            VStack(alignment: .leading, spacing: 12) {
                slider("PITCH", value: $fx.pitch, range: -12...12, left: "Deeper", right: "Higher",
                       readout: String(format: "%+.1f st", fx.pitch))
                slider("BODY", value: $fx.formant, range: -8...8, left: "Bigger · masculine", right: "Smaller · feminine",
                       readout: String(format: "%+.1f", fx.formant))
                Toggle(isOn: Binding(get: { fx.autoTune }, set: { fx.autoTune = $0; fx.preset = "Custom" })) {
                    Text("AUTO-TUNE").font(Theme.title(15)).foregroundStyle(.white)
                }
                .toggleStyle(.switch)
                if fx.autoTune {
                    HStack(spacing: 14) {
                        Picker("Key", selection: Binding(get: { fx.key }, set: { fx.key = $0; fx.preset = "Custom" })) {
                            ForEach(0..<12, id: \.self) { Text(TuneScale.keyNames[$0]).tag($0) }
                        }
                        .frame(width: 120)
                        Picker("Scale", selection: Binding(get: { fx.scale }, set: { fx.scale = $0; fx.preset = "Custom" })) {
                            ForEach(TuneScale.allCases) { Text($0.label).tag($0) }
                        }
                        .frame(width: 170)
                    }
                    slider("RETUNE", value: $fx.retune, range: 0...1, left: "Robotic snap", right: "Natural",
                           readout: fx.retune < 0.05 ? "hard" : String(format: "%.0f ms", fx.retune * 250))
                }
            }
            .padding(14)
            .background(RoundedRectangle(cornerRadius: 10).fill(Color.black.opacity(0.25)))

            HStack {
                Button {
                    if let take { model.previewFX(take, fx: fx, id: previewID) }
                } label: {
                    Label(player.playingID == previewID ? "STOP" : (model.fxBusy ? "PROCESSING…" : "PREVIEW"),
                          systemImage: player.playingID == previewID ? "stop.fill" : "play.fill")
                }
                .buttonStyle(ComicButtonStyle(fill: Theme.cyan, size: 15))
                .disabled(take == nil || model.fxBusy)
                .help(take == nil ? "Record a line for this character first" : "Hear the current settings on the best take")
                Text(take == nil ? "Record a line first to preview." : "Plays the ★ take of \(previewLineKey() ?? "")")
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Reset") { fx = VoiceFX() }.buttonStyle(.borderless)
                Button("Cancel") { player.stop(); dismiss() }.keyboardShortcut(.cancelAction)
                Button("SAVE") {
                    player.stop()
                    model.setFX(fx, for: characterID)
                    dismiss()
                }
                .buttonStyle(ComicButtonStyle(fill: Theme.yellow, size: 15))
                .keyboardShortcut(.defaultAction)
            }
        }
        .frame(width: 640)
        .onAppear { if let c = model.character(characterID) { fx = c.fx } }
    }

    private func slider(_ title: String, value: Binding<Double>, range: ClosedRange<Double>,
                        left: String, right: String, readout: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(title).font(Theme.title(15)).foregroundStyle(.white)
                Spacer()
                Text(readout).font(.system(size: 12, weight: .bold, design: .monospaced)).foregroundStyle(Theme.yellow)
            }
            Slider(value: Binding(get: { value.wrappedValue },
                                  set: { value.wrappedValue = ($0 * 2).rounded() / 2; fx.preset = "Custom" }),
                   in: range)
            HStack {
                Text(left); Spacer(); Text(right)
            }
            .font(.system(size: 10)).foregroundStyle(.secondary)
        }
    }

    /// The selected line if it belongs to this character, otherwise its first recorded line.
    private func previewLine() -> (VoiceLine, TakeInfo)? {
        guard let dir = model.projectDir, let p = model.project else { return nil }
        var candidates = p.lines.filter { $0.characterID == characterID }
        if let sel = model.selectedLine, sel.characterID == characterID {
            candidates.removeAll { $0.id == sel.id }
            candidates.insert(sel, at: 0)
        }
        for l in candidates {
            if let t = model.bestTake(l, in: Store.listTakes(dir, key: l.key)) { return (l, t) }
        }
        return nil
    }

    private func previewTake() -> TakeInfo? { previewLine()?.1 }
    private func previewLineKey() -> String? { previewLine()?.0.key }
}
