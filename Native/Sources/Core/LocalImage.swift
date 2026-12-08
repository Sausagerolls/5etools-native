import SwiftUI

/// Shows an image from the optional image download (Settings > Images). Shows nothing when not downloaded.
struct LocalImage: View {
    let path: String
    var maxHeight: CGFloat = 420
    var tappable = true
    @State private var image: Image?
    @State private var fullScreen = false

    var body: some View {
        Group {
            if let image {
                image.resizable().scaledToFit().frame(maxHeight: maxHeight)
                    .contentShape(Rectangle())
                    .onTapGesture { if tappable { fullScreen = true } }
                    .accessibilityAddTraits(.isButton)
                    .accessibilityHint("Opens the image full screen")
            } else {
                // A real (invisible) view, so `.task` runs; an empty Group never appears and never loads.
                Color.clear.frame(width: 1, height: 1)
            }
        }
        .task(id: path) {
            image = await Self.load(path)
            // Launch argument `-fullScreenImage YES` opens the first image shown (for testing).
            if image != nil, UserDefaults.standard.bool(forKey: "fullScreenImage"), !Self.openedForTest {
                Self.openedForTest = true
                fullScreen = true
            }
        }
        #if os(iOS)
        .fullScreenCover(isPresented: $fullScreen) { if let image { ImageViewer(image: image) } }
        #else
        .sheet(isPresented: $fullScreen) {
            if let image { ImageViewer(image: image).frame(minWidth: 700, minHeight: 700) }
        }
        #endif
    }

    @MainActor private static var openedForTest = false

    static func load(_ path: String) async -> Image? {
        guard let url = ImageLibrary.localURL(path) else { return nil }
        return await Task.detached(priority: .utility) { () -> Image? in
            guard let data = try? Data(contentsOf: url) else { return nil }
            #if os(macOS)
            return NSImage(data: data).map(Image.init(nsImage:))
            #else
            return UIImage(data: data).map(Image.init(uiImage:))
            #endif
        }.value
    }

    /// Path of a creature's token image, following the site's naming (ASCII name, quotes removed).
    static func tokenPath(_ m: JSON) -> String? {
        let name = m["token"]?["name"]?.string ?? m["name"]?.string
        let source = m["token"]?["source"]?.string ?? m["source"]?.string
        guard let name, let source, m["token"] != nil || m["hasToken"]?.bool == true else { return nil }
        let ascii = name.folding(options: .diacriticInsensitive, locale: nil)
            .replacingOccurrences(of: "Æ", with: "AE").replacingOccurrences(of: "æ", with: "ae")
            .replacingOccurrences(of: "\"", with: "")
        return "bestiary/tokens/\(source)/\(ascii).webp"
    }
}

/// Full-screen picture: pinch or scroll to zoom, drag to pan, double-tap to zoom in or reset.
struct ImageViewer: View {
    let image: Image
    @Environment(\.dismiss) private var dismiss
    @State private var scale: CGFloat = 1
    @State private var lastScale: CGFloat = 1
    @State private var offset: CGSize = .zero
    @State private var lastOffset: CGSize = .zero

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Color.black.ignoresSafeArea()
            image.resizable().scaledToFit()
                .scaleEffect(scale)
                .offset(offset)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
                .gesture(
                    MagnifyGesture()
                        .onChanged { scale = max(1, min(8, lastScale * $0.magnification)) }
                        .onEnded { _ in lastScale = scale; if scale == 1 { reset() } }
                        .simultaneously(with: DragGesture()
                            .onChanged { v in
                                guard scale > 1 else { return }
                                offset = CGSize(width: lastOffset.width + v.translation.width,
                                                height: lastOffset.height + v.translation.height)
                            }
                            .onEnded { v in
                                // At normal size, a downward swipe closes the viewer.
                                if scale == 1, v.translation.height > 120 { dismiss() }
                                lastOffset = offset
                            })
                )
                .onTapGesture(count: 2) {
                    withAnimation(.spring) {
                        if scale > 1 { reset() } else { scale = 2.5; lastScale = 2.5 }
                    }
                }
            Button { dismiss() } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 30))
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(.white, .white.opacity(0.25))
            }
            .buttonStyle(.plain)
            .keyboardShortcut(.cancelAction)
            .accessibilityLabel("Close")
            .padding()
        }
    }

    private func reset() {
        scale = 1; lastScale = 1; offset = .zero; lastOffset = .zero
    }
}
