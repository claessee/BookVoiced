import SwiftUI

struct StatusView: View {
    let model: BookVoicedModel
    @State private var showDetails = false
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let error = model.errorMessage {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .top) {
                        Image(systemName: "exclamationmark.circle.fill").foregroundStyle(.orange)
                        Text(error).font(.system(size: 12)).textSelection(.enabled).lineLimit(4)
                        Spacer()
                        Button { model.errorMessage = nil } label: { Image(systemName: "xmark") }
                            .buttonStyle(.plain).accessibilityLabel("Dismiss error")
                    }
                    if !model.diagnostics.isEmpty {
                        DisclosureGroup("Details", isExpanded: $showDetails) {
                            ScrollView { Text(model.diagnostics).font(.system(size: 11, design: .monospaced)).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) }
                                .frame(maxHeight: 90)
                        }.font(.caption)
                    }
                }.padding(14).background(Color.orange.opacity(0.07), in: RoundedRectangle(cornerRadius: 10))
            }
            HStack(alignment: .center, spacing: 14) {
                Image(systemName: model.busy ? "waveform" : (model.completedURL == nil ? "checkmark.circle" : "checkmark.circle.fill"))
                    .foregroundStyle(model.busy || model.completedURL != nil ? Theme.accent : Color.secondary)
                    .font(.system(size: 16))
                VStack(alignment: .leading, spacing: 6) {
                    if model.busy {
                        HStack {
                            Text(NarrationPhase.label(for: model)).fontWeight(.semibold)
                            if let progress = shownProgress { Text("\(Int(progress * 100))%") }
                            if let startedAt = model.startedAt {
                                TimelineView(.periodic(from: startedAt, by: 1)) { context in
                                    Text(Duration.seconds(context.date.timeIntervalSince(startedAt)).formatted(.time(pattern: .minuteSecond)))
                                }
                            }
                        }.font(.caption).foregroundStyle(.secondary)
                    }
                    Text(model.liveStatus).font(.system(size: 12)).lineLimit(2).accessibilityIdentifier("statusText")
                    if model.busy {
                        if let progress = shownProgress { ProgressView(value: progress).tint(Theme.accent) }
                        else { ProgressView().controlSize(.small) }
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
                if model.busy {
                    Button(model.operation == .cancelling ? "Stopping…" : "Cancel", action: model.cancel)
                        .disabled(model.operation == .cancelling || model.operation == .saving).accessibilityIdentifier("cancelButton")
                } else if model.pendingSave != nil {
                    Button { model.saveAgain() } label: { Label("Save Again…", systemImage: "square.and.arrow.down") }
                        .help("Save the verified audiobook without narrating it again")
                        .accessibilityIdentifier("saveAgainButton")
                } else if model.completedURL != nil {
                    Button { model.revealOutput() } label: { Label("Show in Finder", systemImage: "folder") }
                        .accessibilityIdentifier("revealButton")
                }
            }.padding(.horizontal, model.busy ? 14 : 4).padding(.vertical, model.busy ? 10 : 4)
                .background(model.busy ? Theme.surface : Color.clear, in: RoundedRectangle(cornerRadius: 12))
        }
    }
    private var shownProgress: Double? {
        model.operation == .saving || model.operation == .cancelling ? nil : model.progress
    }
}

enum NarrationPhase {
    @MainActor static func label(for model: BookVoicedModel) -> String {
        if model.operation == .saving { return "Saving verified audiobook" }
        if model.operation == .cancelling { return "Stopping safely" }
        return label(phase: model.phase, fallback: model.operation.rawValue.capitalized)
    }

    static func label(phase: String, fallback: String) -> String {
        switch phase {
        case "model_download": return "Downloading local model"
        case "model_verify": return "Preparing voice"
        case "synthesis": return "Narrating"
        case "assembly": return "Joining chapters"
        case "packaging": return "Encoding M4B"
        case "verification": return "Verifying audio"
        default: return fallback
        }
    }
}
