import SwiftUI

struct NarrationPanel: View {
    @Bindable var model: BookVoicedModel
    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    VStack(alignment: .leading, spacing: 6) {
                        Eyebrow(text: "Make it yours")
                        Text("Narration").font(.system(size: 20, weight: .medium))
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        Eyebrow(text: "Your voice")
                        HStack(alignment: .center, spacing: 10) {
                            Image(systemName: "headphones").font(.system(size: 18, weight: .medium))
                                .foregroundStyle(Theme.accent).frame(width: 40, height: 40)
                                .background(Theme.accent.opacity(0.11), in: RoundedRectangle(cornerRadius: 11))
                            VStack(alignment: .leading, spacing: 4) {
                                Picker("Voice", selection: $model.voice) {
                                    ForEach(model.voices) { voice in Text(voice.name).tag(voice.id) }
                                }.labelsHidden().pickerStyle(.menu).accessibilityIdentifier("voicePicker")
                                Text(model.voices.first { $0.id == model.voice }?.detail ?? "English · local synthesis")
                                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                            }
                        }.padding(10).frame(maxWidth: .infinity, alignment: .leading)
                            .background(Theme.paper, in: RoundedRectangle(cornerRadius: 12))
                    }.disabled(model.busy)
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text("Pace").font(.system(size: 12, weight: .medium))
                            Spacer()
                            Text(model.speed.formatted(.number.precision(.fractionLength(1))) + "×")
                                .font(.system(size: 12, weight: .medium, design: .monospaced))
                        }
                        Slider(value: $model.speed, in: 0.5...2, step: 0.1).accessibilityLabel("Narration pace")
                        HStack { Text("Slower"); Spacer(); Text("Faster") }.font(.caption).foregroundStyle(.secondary)
                    }.disabled(model.busy)
                    VStack(alignment: .leading, spacing: 8) {
                        Button(action: model.togglePreview) {
                            Label(model.previewReady ? (model.previewPlaying ? "Pause Sample" : "Play Sample") : "Listen to a Sample",
                                  systemImage: model.previewPlaying ? "pause.fill" : "play.fill")
                                .frame(maxWidth: .infinity)
                        }.buttonStyle(.bordered)
                            .controlSize(.large).disabled(!model.canNarrate).accessibilityIdentifier("previewButton")
                        Text("From section \(model.selectedSection ?? 1) · your selected voice and pace")
                            .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        if model.previewReady {
                            DisclosureGroup("Sample text · \(Int(model.previewDuration.rounded())) sec") {
                                ScrollView { Text(model.previewText).font(.caption).foregroundStyle(.secondary).textSelection(.enabled).padding(.top, 5) }
                                    .frame(maxHeight: 90)
                            }.font(.caption)
                        }
                    }
                    Divider()
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Eyebrow(text: "Save audiobook")
                            Spacer()
                            Button("Choose…", action: model.chooseOutput).controlSize(.small)
                                .disabled(model.busy).accessibilityIdentifier("outputButton")
                        }
                        Label("Chaptered M4B", systemImage: "waveform").font(.system(size: 12, weight: .medium))
                        if let output = model.outputURL {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(output.lastPathComponent).font(.system(size: 12, weight: .medium)).lineLimit(2)
                                Text(output.deletingLastPathComponent().path).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                            }.help(output.path).textSelection(.enabled).id(output)
                        }
                    }
                }.padding(22).frame(maxWidth: .infinity, alignment: .leading)
            }
            VStack(spacing: 10) {
                Button(action: model.convert) {
                    Label("Create Audiobook", systemImage: "waveform.badge.plus").frame(maxWidth: .infinity)
                }.buttonStyle(.borderedProminent).controlSize(.large).disabled(!model.canNarrate)
                    .keyboardShortcut(.return, modifiers: .command).accessibilityIdentifier("convertButton")
                if let reason = model.narrationBlockedReason {
                    Label(reason, systemImage: "info.circle")
                        .font(.callout).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("convertBlockedReason")
                } else if model.book != nil {
                    ListeningEstimate(characters: model.includedCharacterCount, speed: model.speed)
                }
                Text("Made locally on your Mac").font(.caption).foregroundStyle(.secondary)
            }.padding(.horizontal, 22).padding(.top, 12).padding(.bottom, 22)
        }.frame(width: 284).frame(maxHeight: .infinity).card()
        .onChange(of: model.voice) { model.stopPreview() }
        .onChange(of: model.speed) { model.stopPreview() }
    }
}
