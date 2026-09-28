//
//  CameraPreviewView.swift
//  DoggoCollector
//

import SwiftUI
import AVFoundation

struct CameraPreviewView: UIViewRepresentable {
    let camera: CameraService

    func makeUIView(context: Context) -> PreviewUIView {
        let view = PreviewUIView()
        view.videoPreviewLayer.videoGravity = .resizeAspectFill
        // The session is attached on the camera's session queue, never here
        // on the main thread — see CameraService.attachPreviewLayer. (Inline
        // it crashed the morph, decision #32; deferred to the next main-queue
        // turn it still blocked the main thread for the whole capture-graph
        // build, stalling the first shutter taps, decision #44.)
        camera.attachPreviewLayer(view.videoPreviewLayer)
        return view
    }

    func updateUIView(_ uiView: PreviewUIView, context: Context) {}

    final class PreviewUIView: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        var videoPreviewLayer: AVCaptureVideoPreviewLayer {
            layer as! AVCaptureVideoPreviewLayer
        }
    }
}
