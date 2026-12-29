// SPDX-License-Identifier: AGPL-3.0-only

import SwiftUI
import UIKit
import AVKit
import AVFoundation
import NoceanCore

/// Full-screen media viewer matching upstream `MediaViewer.kt`:
/// pinch-to-zoom image viewer (1x–5x) and video/audio player with glass transport controls.
struct MediaViewer: View {
    let kind: MediaKind
    let fileURL: URL
    let label: String?
    let onDismiss: () -> Void
    let onRemove: () -> Void

    @Environment(\.noceanPalette) private var palette
    @State private var appear = false

    var body: some View {
        ZStack {
            Color.black.opacity(0.92)
                .ignoresSafeArea()

            Group {
                switch kind {
                case .image:
                    ZoomableImageView(fileURL: fileURL)
                case .video, .audio:
                    MediaPlayerView(fileURL: fileURL, kind: kind, label: label, palette: palette)
                }
            }
            .scaleEffect(appear ? 1.0 : 0.92)
            .opacity(appear ? 1.0 : 0.0)

            VStack {
                HStack(spacing: 12) {
                    GlassIconButton(
                        systemName: "xmark",
                        label: "Close",
                        tint: .white
                    ) {
                        onDismiss()
                    }
                    .accessibilityIdentifier("media.close")

                    MonoSmallLabel(label ?? "", color: Color.white.opacity(0.85))
                        .frame(maxWidth: .infinity, alignment: .leading)

                    GlassIconButton(
                        systemName: "trash",
                        label: "Remove from note",
                        tint: .white
                    ) {
                        onRemove()
                    }
                    .accessibilityIdentifier("media.remove")
                }
                .padding(.horizontal, 14)
                .padding(.top, 14)

                Spacer()
            }
        }
        .onAppear {
            withAnimation(.spring(response: 0.35, dampingFraction: 0.72)) {
                appear = true
            }
        }
    }
}

/// Pinch-to-zoom (1x–5x) and pan image viewer matching upstream `ZoomableImage`.
private struct ZoomableImageView: View {
    let fileURL: URL

    @State private var image: UIImage?
    @State private var scale: CGFloat = 1.0
    @State private var lastScale: CGFloat = 1.0
    @State private var offset: CGSize = .zero
    @State private var lastOffset: CGSize = .zero

    var body: some View {
        GeometryReader { geo in
            ZStack {
                if let image = image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFit()
                        .frame(width: geo.size.width, height: geo.size.height)
                        .scaleEffect(scale)
                        .offset(offset)
                        .gesture(
                            MagnificationGesture()
                                .onChanged { value in
                                    let next = lastScale * value
                                    scale = min(max(next, 1.0), 5.0)
                                    if scale <= 1.0 {
                                        offset = .zero
                                        lastOffset = .zero
                                    }
                                }
                                .onEnded { _ in
                                    lastScale = scale
                                    if scale <= 1.0 {
                                        scale = 1.0
                                        offset = .zero
                                        lastOffset = .zero
                                    }
                                }
                        )
                        .simultaneousGesture(
                            DragGesture()
                                .onChanged { value in
                                    guard scale > 1.0 else { return }
                                    offset = CGSize(
                                        width: lastOffset.width + value.translation.width,
                                        height: lastOffset.height + value.translation.height
                                    )
                                }
                                .onEnded { _ in
                                    if scale > 1.0 {
                                        lastOffset = offset
                                    } else {
                                        offset = .zero
                                        lastOffset = .zero
                                    }
                                }
                        )
                        .onTapGesture(count: 2) {
                            withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
                                if scale > 1.0 {
                                    scale = 1.0
                                    lastScale = 1.0
                                    offset = .zero
                                    lastOffset = .zero
                                } else {
                                    scale = 2.0
                                    lastScale = 2.0
                                }
                            }
                        }
                } else {
                    ProgressView()
                        .tint(.white)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .task {
            let maxWidth = UIScreen.main.bounds.width * 1.5
            image = await MediaRenderer.shared.decodeImage(fileURL: fileURL, maxWidth: maxWidth)
        }
    }
}

/// Video/audio player with glass transport controls matching upstream `MediaViewer.Player`.
private struct MediaPlayerView: View {
    let fileURL: URL
    let kind: MediaKind
    let label: String?
    let palette: ThemePalette

    @StateObject private var controller = MediaPlayerController()

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                if kind == .video {
                    PlayerLayerView(player: controller.player)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                if kind == .audio {
                    VStack(spacing: 20) {
                        ZStack {
                            Circle()
                                .fill(Color.white.opacity(0.08))
                                .frame(width: 140, height: 140)
                                .overlay(Circle().strokeBorder(Color.white.opacity(0.16), lineWidth: 1))
                            Image(systemName: "waveform")
                                .font(.system(size: 54, weight: .medium))
                                .foregroundStyle(palette.primary)
                        }
                        Text(label ?? "Audio")
                            .font(.custom("Inter-Regular", size: 17).weight(.semibold))
                            .foregroundStyle(.white)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            // Glass transport controls
            HStack(spacing: 12) {
                Button {
                    controller.togglePlayPause()
                } label: {
                    Image(systemName: controller.isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(palette.onPrimary)
                        .frame(width: 46, height: 46)
                        .background(palette.primary, in: Circle())
                }
                .buttonStyle(PressScaleButtonStyle(pressedScale: 0.85))
                .accessibilityLabel(controller.isPlaying ? "Pause" : "Play")

                Slider(
                    value: Binding(
                        get: { controller.duration > 0 ? controller.position / controller.duration : 0 },
                        set: { fraction in
                            controller.seek(to: fraction * controller.duration)
                        }
                    ),
                    in: 0...1
                )
                .tint(palette.primary)

                Text("\(MediaRenderer.formatClock(Int(controller.position))) / \(MediaRenderer.formatClock(Int(controller.duration)))")
                    .font(.custom("GeistMono-Regular", size: 11))
                    .foregroundStyle(Color.white.opacity(0.85))
                    .lineLimit(1)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(
                RoundedRectangle(cornerRadius: 28, style: .continuous)
                    .fill(.ultraThinMaterial)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 28, style: .continuous)
                    .fill(Color.white.opacity(0.10))
            )
            .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 28, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.16), lineWidth: 1)
            )
            .padding(16)
        }
        .padding(.top, 72)
        .onAppear {
            controller.load(url: fileURL)
        }
        .onDisappear {
            controller.teardown()
        }
    }
}

private struct PlayerLayerView: UIViewRepresentable {
    let player: AVPlayer

    func makeUIView(context: Context) -> PlayerContainerView {
        let view = PlayerContainerView()
        view.playerLayer.player = player
        view.playerLayer.videoGravity = .resizeAspect
        return view
    }

    func updateUIView(_ uiView: PlayerContainerView, context: Context) {
        if uiView.playerLayer.player !== player {
            uiView.playerLayer.player = player
        }
    }
}

private final class PlayerContainerView: UIView {
    override class var layerClass: AnyClass { AVPlayerLayer.self }
    var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
}

@MainActor
private final class MediaPlayerController: ObservableObject {
    let player = AVPlayer()
    @Published var isPlaying: Bool = false
    @Published var duration: Double = 0
    @Published var position: Double = 0

    private var timeObserver: Any?
    private var item: AVPlayerItem?
    private var endObserver: NSObjectProtocol?

    func load(url: URL) {
        let asset = AVURLAsset(url: url)
        let playerItem = AVPlayerItem(asset: asset)
        self.item = playerItem
        player.replaceCurrentItem(with: playerItem)

        let interval = CMTime(seconds: 0.1, preferredTimescale: 600)
        timeObserver = player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] time in
            Task { @MainActor in
                guard let self = self else { return }
                let sec = CMTimeGetSeconds(time)
                if sec.isFinite { self.position = sec }
                if self.duration == 0 {
                    let dur = CMTimeGetSeconds(asset.duration)
                    if dur.isFinite && dur > 0 { self.duration = dur }
                }
                self.isPlaying = (self.player.rate != 0)
            }
        }

        Task {
            let dur = try? await asset.load(.duration)
            if let dur = dur {
                let sec = CMTimeGetSeconds(dur)
                if sec.isFinite && sec > 0 {
                    self.duration = sec
                }
            }
        }

        player.play()
        isPlaying = true
    }

    func togglePlayPause() {
        if player.rate == 0 {
            player.play()
            isPlaying = true
        } else {
            player.pause()
            isPlaying = false
        }
    }

    func seek(to time: Double) {
        let clamped = min(max(time, 0), max(duration, 0))
        position = clamped
        player.seek(to: CMTime(seconds: clamped, preferredTimescale: 600))
    }

    func teardown() {
        player.pause()
        if let obs = timeObserver {
            player.removeTimeObserver(obs)
            timeObserver = nil
        }
        if let endObs = endObserver {
            NotificationCenter.default.removeObserver(endObs)
            endObserver = nil
        }
    }
}
