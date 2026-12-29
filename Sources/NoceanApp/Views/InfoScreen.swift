// SPDX-License-Identifier: AGPL-3.0-only

import SwiftUI
import NoceanCore

/// Details about the open note (stats, dates, media disk size) plus about-app info, matching `InfoScreen.kt`.
struct InfoScreen: View {
    let title: String
    let richBody: RichBody
    let createdAt: Int64
    let updatedAt: Int64
    let mediaByteProvider: (Set<String>) -> Int64
    let onBack: () -> Void

    @Environment(\.noceanPalette) private var palette
    @Environment(\.noceanGlass) private var glass

    @State private var mediaBytes: Int64 = 0

    private var stats: NoteStats {
        RichTextEngine.computeStats(for: richBody)
    }

    private var versionName: String {
        (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "0.2.3"
    }

    var body: some View {
        ZStack {
            AuroraBackdrop(glass: glass)
                .ignoresSafeArea()

            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text("Info")
                        .font(.custom("Inter-Regular", size: 32).weight(.bold))
                        .foregroundStyle(palette.onSurface)
                        .padding(.leading, 4)
                        .padding(.top, 64)

                    InfoCardView(heading: "This note") {
                        InfoRowView(label: "Title", value: title.isEmpty ? "Untitled" : title)
                        InfoRowView(label: "Created", value: formatNoceanFullDate(timeMillis: createdAt))
                        InfoRowView(label: "Edited", value: formatNoceanFullDate(timeMillis: updatedAt))
                        InfoDividerView()
                        InfoRowView(label: "Words", value: "\(stats.words)")
                        InfoRowView(label: "Characters", value: "\(stats.characters)")
                        InfoRowView(label: "Paragraphs", value: "\(stats.paragraphs)")
                        InfoRowView(label: "Headings", value: "\(stats.headings)")
                        InfoDividerView()
                        InfoRowView(label: "Images", value: "\(stats.images)")
                        InfoRowView(label: "Videos", value: "\(stats.videos)")
                        InfoRowView(label: "Audio", value: "\(stats.audio)")
                        InfoRowView(label: "Media on disk", value: MediaRenderer.formatBytes(mediaBytes))
                    }

                    InfoCardView(heading: "About Nocean") {
                        Text("Nocean is a pun on the infamous note-taking app Notion: all the notes, none of the cloud.")
                            .font(.system(size: 15))
                            .foregroundStyle(palette.onSurface)

                        Spacer().frame(height: 12)

                        InfoRowView(label: "Version", value: versionName)
                        InfoRowView(label: "Storage", value: "On this device only")
                        InfoRowView(label: "Network", value: "None, fully offline")
                        InfoRowView(label: "License", value: "AGPL-3.0-only")

                        InfoDividerView()

                        Text("Native iOS port of Nocean by Auriel (MIT). Fonts: Inter, Geist Mono, Lora, Playfair Display, DM Serif Display, Nunito, Oswald and Caveat from Google Fonts, under the SIL Open Font License.")
                            .font(.system(size: 13))
                            .foregroundStyle(palette.onSurfaceVariant)
                    }

                    Text("MADE WITH SWIFT + SWIFTUI + UIKIT")
                        .font(.custom("GeistMono-Regular", size: 11))
                        .tracking(0.2)
                        .foregroundStyle(palette.onSurfaceVariant)
                        .frame(maxWidth: .infinity, alignment: .center)
                        .padding(.top, 8)
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 24)
            }
        }
        .overlay(alignment: .topLeading) {
            GlassIconButton(
                systemName: "chevron.left",
                label: "Back",
                identifier: "btn.infoBack"
            ) {
                onBack()
            }
            .padding(.leading, 14)
            .padding(.top, 8)
        }
        .task(id: richBody) {
            let files = Set(richBody.spans.compactMap { span -> String? in
                guard MediaKind.typeNames.contains(span.type) else { return nil }
                return span.value
            })
            let provider = mediaByteProvider
            let computed = await Task.detached(priority: .utility) {
                provider(files)
            }.value
            mediaBytes = computed
        }
    }
}

private struct InfoCardView<Content: View>: View {
    let heading: String
    @ViewBuilder let content: () -> Content

    @Environment(\.noceanPalette) private var palette
    @Environment(\.noceanGlass) private var glass

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(heading.uppercased())
                .font(.custom("GeistMono-Regular", size: 11))
                .tracking(0.2)
                .foregroundStyle(palette.primary)
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(18)
        .modifier(GlassCardModifier(tint: glass.cardTint, glass: glass, cornerRadius: 24))
    }
}

private struct InfoRowView: View {
    let label: String
    let value: String

    @Environment(\.noceanPalette) private var palette

    var body: some View {
        HStack(spacing: 16) {
            Text(label)
                .font(.system(size: 15))
                .foregroundStyle(palette.onSurfaceVariant)
            Spacer(minLength: 8)
            Text(value)
                .font(.custom("GeistMono-Regular", size: 13))
                .foregroundStyle(palette.onSurface)
                .multilineTextAlignment(.trailing)
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .padding(.vertical, 4)
    }
}

private struct InfoDividerView: View {
    @Environment(\.noceanPalette) private var palette

    var body: some View {
        Rectangle()
            .fill(palette.outline.opacity(0.4))
            .frame(height: 1)
            .padding(.vertical, 5)
    }
}
