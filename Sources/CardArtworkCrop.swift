import AppKit
import SwiftUI

enum CardArtworkOrientation: String, CaseIterable, Identifiable {
    case landscape = "横向"
    case portrait = "纵向"

    var id: Self { self }
    var aspect: CGFloat { self == .landscape ? 85.60 / 53.98 : 53.98 / 85.60 }
}

struct CardArtworkCrop {
    let orientation: CardArtworkOrientation
    let zoom: CGFloat
    let center: CGPoint

    func rect(in size: CGSize) -> CGRect {
        let width = min(size.width, size.height * orientation.aspect) / zoom
        let height = width / orientation.aspect
        let x = min(max(0, center.x * size.width - width / 2), max(0, size.width - width))
        let y = min(max(0, center.y * size.height - height / 2), max(0, size.height - height))
        return CGRect(x: x, y: y, width: width, height: height)
    }

    func png(from image: CGImage) throws -> Data {
        let size = CGSize(width: image.width, height: image.height)
        let rect = rect(in: size)
        let pixels = rect.integral.intersection(CGRect(origin: .zero, size: size))
        let aspect = orientation.aspect
        let longEdge = min(960, max(1, Int(max(pixels.width, pixels.height))))
        let width = orientation == .landscape ? longEdge : max(1, Int((CGFloat(longEdge) * aspect).rounded()))
        let height = orientation == .portrait ? longEdge : max(1, Int((CGFloat(longEdge) / aspect).rounded()))
        guard let crop = image.cropping(to: pixels),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            throw CocoaError(.fileWriteUnknown)
        }
        context.interpolationQuality = .high
        context.draw(crop, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let result = context.makeImage() else { throw CocoaError(.fileWriteUnknown) }
        return try ArtworkImage.png(result)
    }
}

struct CardArtworkCropEditor: View {
    let image: CGImage
    let onBack: () -> Void
    let onApply: (Data) -> Void
    @State private var orientation: CardArtworkOrientation = .landscape
    @State private var zoom: CGFloat = 1
    @State private var center = CGPoint(x: 0.5, y: 0.5)
    @GestureState private var drag: CGSize = .zero
    @State private var error: String?

    private var imageSize: CGSize { CGSize(width: image.width, height: image.height) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: "crop").font(.title2).foregroundStyle(Art.warmInk).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text("裁剪卡面").font(.title2.bold()).accessibilityAddTraits(.isHeader)
                    Text("拖动取景，比例锁定为银行卡 ID-1。")
                        .font(.callout).foregroundStyle(Art.muted)
                }
                Spacer()
                Picker("卡面方向", selection: $orientation) {
                    ForEach(CardArtworkOrientation.allCases) { Text($0.rawValue).tag($0) }
                }.pickerStyle(.segmented).labelsHidden().frame(width: 144)
            }.padding(20)
            Divider()
            preview.frame(height: 300).frame(maxWidth: .infinity).padding(14)
            HStack(spacing: 10) {
                Image(systemName: "minus.magnifyingglass").accessibilityHidden(true)
                Slider(value: $zoom, in: 1...8).accessibilityLabel("放大卡面")
                Text("\(Int(zoom * 100))%")
                    .font(.callout.monospacedDigit()).foregroundStyle(Art.muted).frame(width: 48)
                Button("重置", systemImage: "arrow.counterclockwise") { reset() }
            }.padding(.horizontal, 22).padding(.bottom, 16)
            Divider()
            HStack(spacing: 10) {
                Button("返回选图", action: onBack).keyboardShortcut(.cancelAction)
                Spacer()
                if let error { Text(error).font(.caption).foregroundStyle(Art.warmInk) }
                Button("应用裁剪") { apply() }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
            }.padding(16)
        }
        .onChange(of: orientation) { _, _ in reset() }
        .onChange(of: zoom) { _, _ in center = normalizedCenter(for: .zero, scale: 1) }
    }

    private var preview: some View {
        let aspect = orientation.aspect
        let width = min(470, 300 * aspect)
        let height = width / aspect
        let scale = width / CardArtworkCrop(orientation: orientation, zoom: zoom, center: center).rect(in: imageSize).width
        let position = normalizedCenter(for: drag, scale: scale)
        return Image(decorative: image, scale: 1)
            .resizable().interpolation(.high)
            .frame(width: imageSize.width * scale, height: imageSize.height * scale)
            .offset(x: (0.5 - position.x) * imageSize.width * scale,
                    y: (0.5 - position.y) * imageSize.height * scale)
            .frame(width: width, height: height)
            .background(Art.surface)
            .clipShape(RoundedRectangle(cornerRadius: 13))
            .overlay { RoundedRectangle(cornerRadius: 13).strokeBorder(Art.stroke, lineWidth: 1).allowsHitTesting(false) }
            .contentShape(RoundedRectangle(cornerRadius: 13))
            .gesture(DragGesture(minimumDistance: 0)
                .updating($drag) { value, state, _ in state = value.translation }
                .onEnded { value in center = normalizedCenter(for: value.translation, scale: scale) })
            .focusable()
            .onMoveCommand { direction in nudge(direction, scale: scale) }
            .accessibilityLabel("裁剪取景")
            .accessibilityHint("拖动图片，或用方向键调整位置")
    }

    private func normalizedCenter(for offset: CGSize, scale: CGFloat) -> CGPoint {
        let requested = CGPoint(x: center.x - offset.width / (imageSize.width * scale),
                                y: center.y - offset.height / (imageSize.height * scale))
        let rect = CardArtworkCrop(orientation: orientation, zoom: zoom, center: requested).rect(in: imageSize)
        return CGPoint(x: rect.midX / imageSize.width, y: rect.midY / imageSize.height)
    }

    private func nudge(_ direction: MoveCommandDirection, scale: CGFloat) {
        let offset: CGSize
        switch direction {
        case .left: offset = CGSize(width: 10, height: 0)
        case .right: offset = CGSize(width: -10, height: 0)
        case .up: offset = CGSize(width: 0, height: 10)
        case .down: offset = CGSize(width: 0, height: -10)
        @unknown default: return
        }
        center = normalizedCenter(for: offset, scale: scale)
    }

    private func reset() {
        center = CGPoint(x: 0.5, y: 0.5)
        zoom = 1
        error = nil
    }

    private func apply() {
        do { onApply(try CardArtworkCrop(orientation: orientation, zoom: zoom, center: center).png(from: image)) }
        catch { self.error = "卡面裁剪失败，请换一张图片重试。" }
    }
}
