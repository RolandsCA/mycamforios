import PhotosUI
import SwiftUI

/// Full screen "camera" that shows a picked picture as if it were a live feed.
struct FakeCameraScreen: View {
    @State private var current: UIImage
    @State private var replacement: PhotosPickerItem?
    @State private var zoom: CGFloat = 1
    @State private var stageSize: CGSize = CGSize(width: 375, height: 667)
    @State private var shareItem: ShareItem?
    @State private var isWorking = false
    @State private var errorMessage: String?

    @Environment(\.dismiss) private var dismiss

    init(photo: UIImage) {
        _current = State(initialValue: photo)
    }

    var body: some View {
        GeometryReader { proxy in
            ZStack {
                Color.black
                stage
            }
            .onAppear { stageSize = proxy.size }
        }
        .background(Color.black.ignoresSafeArea())
        .persistentSystemOverlays(.hidden)
        .task(id: replacement) { await swapPhoto() }
        .sheet(item: $shareItem) { ShareSheet(items: $0.activityItems) }
        .alert(
            "Something went wrong",
            isPresented: Binding(
                get: { errorMessage != nil },
                set: { if !$0 { errorMessage = nil } }
            )
        ) {
            Button("OK", role: .cancel) { errorMessage = nil }
        } message: {
            Text(errorMessage ?? "")
        }
        .onAppear {
            withAnimation(.easeInOut(duration: 7).repeatForever(autoreverses: true)) {
                zoom = 1.07
            }
        }
    }

    // MARK: - Live view

    private var stage: some View {
        ZStack {
            Image(uiImage: current)
                .resizable()
                .scaledToFill()
                .scaleEffect(zoom)
                .ignoresSafeArea()

            shade.ignoresSafeArea()

            chrome(thumbnail: AnyView(thumbnailPicker))
        }
    }

    private var shade: some View {
        LinearGradient(
            colors: [
                Color.black.opacity(0.45),
                .clear,
                .clear,
                Color.black.opacity(0.6)
            ],
            startPoint: .top,
            endPoint: .bottom
        )
    }

    // MARK: - Chrome

    private func chrome(thumbnail: AnyView) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Button {
                    dismiss()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 38, height: 38)
                        .background(Color.black.opacity(0.35), in: Circle())
                }
                .buttonStyle(.plain)

                Spacer()

                if isWorking {
                    HStack(spacing: 6) {
                        Circle().fill(.red).frame(width: 9, height: 9)
                        Text("REC").font(.caption2.bold()).tracking(1)
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Color.black.opacity(0.35), in: Capsule())
                }

                Spacer()

                Image(systemName: "bolt.slash.fill")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 38, height: 38)
                    .background(Color.black.opacity(0.35), in: Circle())
            }
            .padding(.horizontal, 16)
            .padding(.top, 6)

            Spacer()

            HStack {
                thumbnail

                Spacer()

                Button {
                    capture()
                } label: {
                    ZStack {
                        Circle().stroke(Color.white, lineWidth: 4).frame(width: 76, height: 76)
                        Circle().fill(Color.white).frame(width: 64, height: 64)
                    }
                }
                .buttonStyle(.plain)

                Spacer()

                Button {
                    record()
                } label: {
                    ZStack {
                        Circle().stroke(Color.white.opacity(0.9), lineWidth: 3).frame(width: 46, height: 46)
                        if isWorking {
                            ProgressView().tint(.white)
                        } else {
                            Circle().fill(Color.red).frame(width: 34, height: 34)
                        }
                    }
                }
                .buttonStyle(.plain)
                .disabled(isWorking)
            }
            .padding(.horizontal, 26)
            .padding(.bottom, 14)
        }
    }

    private var thumbnail: some View {
        Image(uiImage: current)
            .resizable()
            .scaledToFill()
            .frame(width: 44, height: 44)
            .clipShape(Circle())
            .overlay(Circle().stroke(Color.white.opacity(0.5), lineWidth: 1))
    }

    private var thumbnailPicker: some View {
        PhotosPicker(selection: $replacement, matching: .images) {
            thumbnail
        }
        .buttonStyle(.plain)
    }

    // MARK: - Capture

    /// The picture we share: the whole camera screen, exactly as it looks right now.
    private var captureSize: CGSize {
        let width: CGFloat = 1080
        let height = stageSize.width > 0 ? (stageSize.height / stageSize.width) * width : 1920
        return CGSize(width: width, height: height)
    }

    private var captureStage: some View {
        let scale = captureSize.width / max(stageSize.width, 1)

        return ZStack {
            Image(uiImage: current)
                .resizable()
                .scaledToFill()
                .scaleEffect(zoom)

            shade

            chrome(thumbnail: AnyView(thumbnail))
                .frame(width: stageSize.width, height: stageSize.height)
                .scaleEffect(scale)
        }
        .frame(width: captureSize.width, height: captureSize.height)
        .clipped()
    }

    private func capture() {
        Task { @MainActor in
            let renderer = ImageRenderer(content: captureStage)
            renderer.scale = 1
            renderer.proposedSize = ProposedViewSize(width: captureSize.width, height: captureSize.height)

            guard let shot = renderer.uiImage else { return }
            shareItem = .image(shot)
            _ = await Library.save(image: shot)
        }
    }

    private func record() {
        Task { @MainActor in
            guard !isWorking else { return }
            isWorking = true

            do {
                let size = Recorder.videoSize(for: current)
                let frame = current.filled(in: size)
                let url = try await Recorder.record(frames: frame, seconds: 5)

                isWorking = false
                shareItem = .video(url)
                _ = await Library.save(video: url)
            } catch {
                isWorking = false
                errorMessage = error.localizedDescription
            }
        }
    }

    private func swapPhoto() async {
        guard let replacement,
              let data = try? await replacement.loadTransferable(type: Data.self),
              let image = UIImage(data: data)
        else { return }

        Task { @MainActor in current = image }
    }
}
