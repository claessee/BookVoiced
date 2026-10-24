import SwiftUI

struct StatusView: View {
    @ObservedObject var model: BookVoicedModel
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
            HStack(spacing: 14) {
                if model.busy {
                    if let progress = model.progress {
                        ProgressView(value: progress).frame(width: 130)
                    } else { ProgressView().controlSize(.small).frame(width: 20) }
                } else {
                    Image(systemName: model.completedURL == nil ? "checkmark.circle" : "checkmark.circle.fill")
                        .foregroundStyle(model.completedURL == nil ? Color.secondary : Theme.accent)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text(model.status).font(.system(size: 12)).lineLimit(2).accessibilityIdentifier("statusText")
                    if model.busy {
                        HStack(spacing: 8) {
                            Text(phaseLabel).fontWeight(.medium)
                            if let progress = model.progress { Text("\(Int(progress * 100))%") }
                            if let startedAt = model.startedAt {
                                TimelineView(.periodic(from: startedAt, by: 1)) { context in
                                    Text(Duration.seconds(context.date.timeIntervalSince(startedAt)).formatted(.time(pattern: .minuteSecond)))
                                }
                            }
                        }.font(.system(size: 10, design: .monospaced)).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                if model.busy {
                    Button(model.operation == .cancelling ? "Stopping…" : "Cancel", action: model.cancel)
                        .disabled(model.operation == .cancelling).accessibilityIdentifier("cancelButton")
                } else if model.completedURL != nil {
                    Button { model.revealOutput() } label: { Label("Show in Finder", systemImage: "folder") }
                        .accessibilityIdentifier("revealButton")
                }
            }.padding(.horizontal, 4).padding(.vertical, 4)
        }
    }
    private var phaseLabel: String {
        switch model.phase {
        case "model_download": return "Downloading local model"
        case "model_verify": return "Preparing voice"
        case "synthesis": return "Narrating"
        case "assembly": return "Joining chapters"
        case "packaging": return "Encoding M4B"
        case "verification": return "Verifying audio"
        default: return model.operation.rawValue.capitalized
        }
    }
}
