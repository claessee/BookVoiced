import AppKit
import SwiftUI

struct BookHeaderView: View {
    @ObservedObject var model: BookVoicedModel
    var body: some View {
        HStack(spacing: 20) {
            Group {
                if let value = model.book?.coverBase64, let data = Data(base64Encoded: value), let image = NSImage(data: data) {
                    Image(nsImage: image).resizable().scaledToFit()
                } else {
                    Image(systemName: "book.closed").font(.system(size: 30, weight: .light)).foregroundStyle(Theme.accent)
                        .frame(maxWidth: .infinity, maxHeight: .infinity).background(Theme.accent.opacity(0.08))
                }
            }
            .frame(width: 94, height: 124)
            .clipShape(RoundedRectangle(cornerRadius: 4))
            .shadow(color: .black.opacity(0.12), radius: 5, x: 0, y: 3)
            .accessibilityLabel("Book cover")
            VStack(alignment: .leading, spacing: 7) {
                Eyebrow(text: "Your book")
                Text(model.book?.title ?? "Reading your book…")
                    .font(.system(size: 28, weight: .medium, design: .serif)).lineLimit(2).textSelection(.enabled)
                Text(model.book?.author.flatMap { $0.isEmpty ? nil : $0 } ?? model.sourceURL?.lastPathComponent ?? "")
                    .font(.system(size: 13)).foregroundStyle(.secondary).textSelection(.enabled)
                if model.book != nil {
                    HStack(spacing: 12) {
                        Text(model.languageName)
                        Text("·")
                        Text("\(model.sections.count) sections")
                        Text("·")
                        Text("\((model.book?.characterCount ?? 0).formatted()) characters")
                    }.font(.caption).foregroundStyle(.secondary)
                }
                if model.hasFallbackCover {
                    Picker("Cover style", selection: Binding(get: { model.fallbackCoverStyle }, set: { _ = model.setFallbackCoverStyle($0) })) {
                        ForEach(FallbackCoverStyle.allCases) { style in Text(style.title).tag(style) }
                    }.frame(maxWidth: 220).disabled(model.busy)
                        .help("Choose a style for the cover shown here and embedded in your audiobook")
                        .accessibilityIdentifier("coverStylePicker")
                }
            }
            Spacer(minLength: 8)
            VStack(spacing: 8) {
                Button("Open Another File…", action: model.chooseBook).disabled(model.busy)
                Button("Paste Text…") { model.showTextEditor = true }.disabled(model.busy || !model.engineReady)
            }
        }.padding(22).frame(maxWidth: .infinity, alignment: .leading).card()
    }
}

struct BookInspectorView: View {
    @ObservedObject var model: BookVoicedModel
    @State private var showAllText = false
    @State private var showNotices = false

    var body: some View {
        HSplitView {
            VStack(alignment: .leading, spacing: 0) {
                HStack { Eyebrow(text: "Reading order"); Spacer(); Text("\(model.sections.count)").font(.caption).foregroundStyle(.tertiary) }
                    .padding(16)
                HStack {
                    Spacer()
                    Button(model.ignoredSections.isEmpty ? "Deselect All" : "Select All") {
                        if model.ignoredSections.isEmpty {
                            model.ignoredSections = Set(model.sections.map(\.index))
                        } else {
                            model.ignoredSections.removeAll()
                        }
                    }
                    .disabled(model.busy || model.sections.isEmpty)
                    .accessibilityIdentifier("toggleAllSectionsButton")
                }.padding(.horizontal, 16).padding(.bottom, 10)
                Divider()
                List(selection: $model.selectedSection) {
                    ForEach(model.sections) { section in
                        HStack(alignment: .top, spacing: 10) {
                            Toggle("Include \(section.title)", isOn: Binding(
                                get: { !model.ignoredSections.contains(section.index) },
                                set: { included in
                                    if included { model.ignoredSections.remove(section.index) }
                                    else { model.ignoredSections.insert(section.index) }
                                }
                            )).labelsHidden().toggleStyle(.checkbox)
                                .help(model.ignoredSections.contains(section.index) ? "Include this section" : "Ignore this section")
                            Text(String(format: "%02d", section.index)).font(.system(size: 11, weight: .medium, design: .monospaced))
                                .foregroundStyle(.secondary).frame(width: 21, alignment: .leading).padding(.top, 2)
                            VStack(alignment: .leading, spacing: 5) {
                                Text(section.title).font(.system(size: 12, weight: .medium)).lineLimit(3)
                                Text("\(section.charCount.formatted()) characters").font(.system(size: 10)).foregroundStyle(.secondary)
                                if let duration = NarrationEstimate.label(characters: section.charCount, speed: model.speed) {
                                    Text("About \(duration)").font(.system(size: 10)).foregroundStyle(Theme.accent)
                                        .help("Approximate listening length at the selected pace")
                                }
                            }
                        }
                        .opacity(model.ignoredSections.contains(section.index) ? 0.5 : 1)
                        .padding(.vertical, 7).tag(section.index)
                        .help("\(section.href) · Name from \(section.titleSource)")
                    }
                }
                .listStyle(.sidebar).scrollContentBackground(.hidden)
                .disabled(model.busy)
                .accessibilityIdentifier("sectionList")
                Text("Uncheck sections to ignore them. They remain in the original book.")
                    .font(.caption).foregroundStyle(.secondary).padding(16)
            }.frame(minWidth: 190, idealWidth: 220, maxWidth: 300).card().padding(.trailing, 6)
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Eyebrow(text: showAllText ? "Complete extraction" : "Section \(model.selectedSection ?? 1)")
                        Text(showAllText ? "All extracted text" : model.section?.title ?? "Extracted text")
                            .font(.system(size: 13, weight: .semibold)).lineLimit(2)
                    }
                    Spacer(minLength: 8)
                    Picker("Text scope", selection: $showAllText) {
                        Text("Section").tag(false); Text("All").tag(true)
                    }.pickerStyle(.segmented).labelsHidden().frame(width: 114)
                }.padding(16)
                Divider()
                ExtractedTextView(text: displayedText, identity: "\(model.sourceURL?.path ?? ""):\(showAllText ? "all" : String(model.selectedSection ?? 1))")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Theme.paper)
                if !model.notices.isEmpty || model.languageNotice != nil {
                    Divider()
                    DisclosureGroup(isExpanded: $showNotices) {
                        ScrollView {
                            VStack(alignment: .leading, spacing: 10) {
                                if let notice = model.languageNotice { Text(notice).foregroundStyle(.orange) }
                                ForEach(Array(model.notices.enumerated()), id: \.offset) { item in Text(item.element) }
                            }.font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading).padding(.top, 10)
                        }.frame(maxHeight: 130)
                    } label: {
                        Label("Book notices (\(model.notices.count + (model.languageNotice == nil ? 0 : 1)))", systemImage: "info.circle")
                            .font(.system(size: 12, weight: .medium))
                    }.padding(14)
                }
            }.frame(minWidth: 300).card().padding(.leading, 6)
        }
        .onChange(of: model.selectedSection) { model.stopPreview() }
    }

    private var displayedText: String {
        if showAllText { return model.sections.map { "\($0.index). \($0.title)\n\n\($0.text)" }.joined(separator: "\n\n────────\n\n") }
        return model.section?.text ?? "Reading your text…"
    }
}
