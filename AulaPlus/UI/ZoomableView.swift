import SwiftUI
import UIKit

/// Pinch to zoom, drag to move when zoomed, double-tap to zoom in on a spot (and out again) – like the Photos app.
/// Built on UIScrollView, so it plays well with the page swipe around it: when zoomed you pan,
/// at the edge (or not zoomed) the next photo swipes in.
struct ZoomableView<Content: View>: UIViewRepresentable {
    /// Change this value to zoom back out (e.g. when another photo is shown).
    var resetToken: Int
    @Binding var isZoomed: Bool
    var onSingleTap: () -> Void = {}
    @ViewBuilder var content: () -> Content

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> UIScrollView {
        let scroll = CenteringScrollView()
        scroll.delegate = context.coordinator
        scroll.minimumZoomScale = 1
        scroll.maximumZoomScale = 5
        scroll.bouncesZoom = true
        scroll.showsVerticalScrollIndicator = false
        scroll.showsHorizontalScrollIndicator = false
        scroll.contentInsetAdjustmentBehavior = .never
        scroll.backgroundColor = .clear

        let host = context.coordinator.host
        host.view.backgroundColor = .clear
        host.safeAreaRegions = []   // the photo fills the page; no safe-area padding inside the zoom
        host.view.translatesAutoresizingMaskIntoConstraints = true
        scroll.addSubview(host.view)
        scroll.zoomed = host.view

        let double = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.doubleTap(_:)))
        double.numberOfTapsRequired = 2
        scroll.addGestureRecognizer(double)
        let single = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.singleTap))
        single.require(toFail: double)
        scroll.addGestureRecognizer(single)
        return scroll
    }

    func updateUIView(_ scroll: UIScrollView, context: Context) {
        context.coordinator.parent = self
        context.coordinator.host.rootView = AnyView(content())
        if context.coordinator.lastReset != resetToken {
            context.coordinator.lastReset = resetToken
            scroll.setZoomScale(1, animated: false)
        }
    }

    @MainActor
    final class Coordinator: NSObject, UIScrollViewDelegate {
        var parent: ZoomableView
        let host: UIHostingController<AnyView>
        var lastReset: Int

        init(_ parent: ZoomableView) {
            self.parent = parent
            self.host = UIHostingController(rootView: AnyView(parent.content()))
            self.lastReset = parent.resetToken
        }

        func viewForZooming(in scrollView: UIScrollView) -> UIView? { host.view }

        func scrollViewDidZoom(_ scrollView: UIScrollView) {
            (scrollView as? CenteringScrollView)?.centerContent()
            let zoomed = scrollView.zoomScale > 1.01
            if zoomed != parent.isZoomed { parent.isZoomed = zoomed }
        }

        @objc func doubleTap(_ g: UITapGestureRecognizer) {
            guard let scroll = g.view as? UIScrollView else { return }
            if scroll.zoomScale > 1.01 {
                scroll.setZoomScale(1, animated: true)
            } else {
                let p = g.location(in: host.view)
                let scale: CGFloat = 2.5
                let size = CGSize(width: scroll.bounds.width / scale, height: scroll.bounds.height / scale)
                scroll.zoom(to: CGRect(x: p.x - size.width / 2, y: p.y - size.height / 2, width: size.width, height: size.height), animated: true)
            }
        }

        @objc func singleTap() { parent.onSingleTap() }
    }
}

/// Keeps the zoomed view the size of the screen at 1× and centred when smaller than the screen.
final class CenteringScrollView: UIScrollView {
    weak var zoomed: UIView?

    override func layoutSubviews() {
        super.layoutSubviews()
        guard let v = zoomed else { return }
        if zoomScale <= 1.001 {
            v.frame = CGRect(origin: .zero, size: bounds.size)
            contentSize = bounds.size
        }
        centerContent()
    }

    func centerContent() {
        guard let v = zoomed else { return }
        let dx = max(0, (bounds.width - v.frame.width) / 2)
        let dy = max(0, (bounds.height - v.frame.height) / 2)
        contentInset = UIEdgeInsets(top: dy, left: dx, bottom: dy, right: dx)
    }
}
