import PhotosUI
import SwiftUI

struct ContentView: View {
    @State private var pickerItem: PhotosPickerItem?
    @State private var photo: UIImage?
    @State private var showCamera = false

    var body: some View {
        ZStack {
            LinearGradient(
                colors: [
                    Color(red: 0.09, green: 0.10, blue: 0.14),
                    Color(red: 0.02, green: 0.02, blue: 0.03)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea()

            VStack(spacing: 24) {
                Spacer()

                Image(systemName: "camera.aperture")
                    .font(.system(size: 78, weight: .ultraLight))
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(.white)

                VStack(spacing: 10) {
                    Text("Emulate Camera")
                        .font(.system(size: 34, weight: .bold))

                    Text("Pick a picture and the camera shows it like it is live. Take a shot and send it to your friends.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 24)
                }

                PhotosPicker(selection: $pickerItem, matching: .images) {
                    Label("Emulate Camera", systemImage: "camera.fill")
                        .font(.headline)
                        .padding(.horizontal, 30)
                        .padding(.vertical, 16)
                        .background(Color.white, in: Capsule())
                        .foregroundStyle(.black)
                }

                Spacer()
            }
            .padding(.vertical, 30)
        }
        .task(id: pickerItem) { await openPickedItem() }
        .fullScreenCover(isPresented: $showCamera) {
            if let photo {
                FakeCameraScreen(photo: photo)
            }
        }
    }

    private func openPickedItem() async {
        guard let pickerItem,
              let data = try? await pickerItem.loadTransferable(type: Data.self),
              let image = UIImage(data: data)
        else { return }

        Task { @MainActor in
            photo = image
            showCamera = true
        }
    }
}
