import AppKit
import SwiftUI
import UniformTypeIdentifiers

enum CardArtworkSource: String, Codable {
    case cardentify
}

enum CardArtworkSelection {
    case builtIn(Int?)
    case image(Data, CardArtworkSource?)
}

struct CardArtworkChooser: View {
    @Environment(\.dismiss) private var dismiss
    let card: Card
    let savedCards: [Card]
    let apply: (CardArtworkSelection) -> Void

    @State private var section = Section.gallery
    @State private var search = ""
    @State private var selectionID: String?
    @State private var choosingFile = false
    @State private var imported: CGImage?
    @State private var importSource: CardArtworkSource?
    @State private var error: String?

    private enum Section: String, Hashable, CaseIterable {
        case gallery = "已有卡面"
        case cardentify = "Cardentify"
        case image = "本机图片"

        var source: CardArtworkSource? { self == .cardentify ? .cardentify : nil }
    }

    private struct Choice: Identifiable {
        let id: String
        let title: String
        let subtitle: String
        let selection: CardArtworkSelection
        var image: NSImage?
        var symbol = "creditcard"
    }

    var body: some View {
        Group {
            if let imported {
                CardArtworkCropEditor(image: imported, onBack: { self.imported = nil }) { data in
                    select(.image(data, importSource))
                }
            } else {
                chooser
            }
        }
        .frame(width: 660)
        .background(Art.sidebar)
        .foregroundStyle(Art.ink)
        .fileImporter(isPresented: $choosingFile, allowedContentTypes: [.image], onCompletion: importFile)
    }

    private var chooser: some View {
        let choices = visibleChoices
        let selected = section == .gallery ? choices.first { $0.id == selectionID } : nil
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: "creditcard").font(.title2).foregroundStyle(Art.warmInk).accessibilityHidden(true)
                Text("选择卡面").font(.title2.bold()).accessibilityAddTraits(.isHeader)
                Spacer()
                Picker("卡面来源", selection: $section) {
                    ForEach(Section.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }.pickerStyle(.segmented).labelsHidden().frame(width: 282)
            }.padding(20)
            Divider()
            if section == .gallery {
                gallery(choices)
            } else {
                importPanel
            }
            Divider()
            HStack(spacing: 9) {
                if let error { Text(error).font(.callout).foregroundStyle(Art.warmInk) }
                Spacer()
                Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
                if section == .gallery {
                    Button("应用卡面") { if let selected { select(selected.selection) } }
                        .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction).disabled(selected == nil)
                }
            }.padding(16)
        }.onChange(of: section) { _, _ in error = nil }
    }

    private func gallery(_ choices: [Choice]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Image(systemName: "magnifyingglass").foregroundStyle(Art.muted).accessibilityHidden(true)
                TextField("搜索卡名或银行", text: $search).textFieldStyle(.plain).accessibilityLabel("搜索卡名或银行")
            }.padding(9).background(Art.surface, in: RoundedRectangle(cornerRadius: 9))
            ScrollView {
                if choices.isEmpty {
                    ContentUnavailableView.search(text: search)
                } else {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 171), spacing: 12, alignment: .top)], spacing: 12) {
                        ForEach(choices) { choice in tile(choice) }
                    }
                }
            }
        }.padding(17).frame(height: 350)
    }

    private func tile(_ choice: Choice) -> some View {
        let selected = selectionID == choice.id
        return Button {
            selectionID = choice.id
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                ZStack(alignment: .topTrailing) {
                    Group {
                        if let image = choice.image {
                            Image(nsImage: image).resizable().scaledToFit().padding(6)
                        } else {
                            Image(systemName: choice.symbol).font(.system(size: 26)).foregroundStyle(Art.muted)
                        }
                    }
                    .frame(maxWidth: .infinity).frame(height: 83)
                    .background(Art.canvas, in: RoundedRectangle(cornerRadius: 8))
                    if selected {
                        Image(systemName: "checkmark.circle.fill").padding(6).foregroundStyle(Art.warmInk)
                    }
                }.accessibilityHidden(true)
                Text(choice.title).font(.callout.weight(.semibold)).lineLimit(1)
                if !choice.subtitle.isEmpty {
                    Text(choice.subtitle).font(.caption).foregroundStyle(Art.muted).lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(8).background(Art.surface, in: RoundedRectangle(cornerRadius: 12))
            .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(selected ? Art.coral : Art.stroke, lineWidth: selected ? 2 : 1) }
            .contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var visibleChoices: [Choice] {
        var automatic = card
        automatic.artworkID = nil
        let builtIn = CardArtwork.choices(for: card).compactMap { face -> Choice? in
            guard let image = face.image else { return nil }
            return Choice(id: "built-in-\(face.id)", title: face.name,
                          subtitle: [card.displayBank, face.network].filter { !$0.isEmpty }.joined(separator: " · "),
                          selection: .builtIn(face.id), image: image)
        }
        let personal = ([card] + savedCards.filter { $0.id != card.id }).compactMap { saved -> Choice? in
            guard let data = saved.customArtwork, let image = NSImage(data: data) else { return nil }
            return Choice(id: "saved-\(saved.id)", title: saved.name, subtitle: saved.displayBank,
                          selection: .image(data, saved.customArtworkSource), image: image)
        }
        let choices = [Choice(id: "automatic", title: "自动匹配", subtitle: "使用匹配的内置卡面",
                              selection: .builtIn(nil), image: CardArtwork.matching(automatic)?.image, symbol: "sparkles"),
                       Choice(id: "generic", title: "通用卡面", subtitle: "显示卡组织标识",
                              selection: .builtIn(CardArtwork.genericID), symbol: "creditcard")] + builtIn + personal
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return choices }
        return choices.filter { "\($0.title) \($0.subtitle)".localizedStandardContains(query) }
    }

    private var importPanel: some View {
        VStack(spacing: 13) {
            Image(systemName: section == .cardentify ? "globe" : "photo.on.rectangle.angled")
                .font(.system(size: 28, weight: .medium)).foregroundStyle(Art.warmInk).accessibilityHidden(true)
            Text(section == .cardentify ? "从 Cardentify 选图" : "导入自定义卡面").font(.title3.bold())
            Text(section == .cardentify ? "在官网选好单张卡面，复制图片或下载文件，再回到这里导入。" : "选取或粘贴图片，然后调整银行卡比例的取景框。")
                .font(.callout).foregroundStyle(Art.muted).multilineTextAlignment(.center)
            if section == .cardentify {
                Link(destination: CardArtwork.sourceURL) { Label("打开 Cardentify 官网", systemImage: "arrow.up.right.square") }
            }
            HStack(spacing: 10) {
                Button("选择图片文件…", systemImage: "folder") {
                    importSource = section.source
                    error = nil
                    choosingFile = true
                }
                Button("粘贴图片", systemImage: "clipboard", action: paste)
            }.padding(.top, 3)
        }.padding(24).frame(maxWidth: .infinity).frame(height: 350)
    }

    private func paste() {
        let board = NSPasteboard.general
        do {
            guard let data = board.data(forType: .png) ?? board.data(forType: .tiff) else {
                error = "剪贴板里没有可导入的图片。"
                return
            }
            imported = try ArtworkImage.read(data, maxDimension: 3000)
            importSource = section.source
            error = nil
        } catch { self.error = "无法读取剪贴板里的图片，可重新复制或选择图片文件。" }
    }

    private func importFile(_ result: Result<URL, Error>) {
        do {
            imported = try ArtworkImage.read(result.get(), maxDimension: 3000)
            error = nil
        } catch let failure as CocoaError where failure.code == .userCancelled {
            return
        } catch {
            self.error = "无法打开这张图片，请选择可读取的图片文件。"
        }
    }

    private func select(_ selection: CardArtworkSelection) {
        apply(selection)
        dismiss()
    }
}
