import ColoringKit
import SwiftUI
import UIKit

/// SwiftUI wrapper around the zoomable UIKit canvas.
struct CanvasView: UIViewRepresentable {
    let controller: CanvasController
    let pencilOnly: Bool

    func makeUIView(context: Context) -> CanvasScrollView {
        let view = CanvasScrollView(controller: controller)
        controller.surface = view
        return view
    }

    func updateUIView(_ view: CanvasScrollView, context: Context) {
        view.pencilOnly = pencilOnly
    }
}

/// Two fingers pan and zoom; one finger (or the Pencil) colors. In pencil-only mode
/// fingers pan with one touch and never draw.
final class CanvasScrollView: UIScrollView, UIScrollViewDelegate, CanvasSurface {
    /// The page is laid out at 1024 pt (2 canvas pixels per point) and zoomed to fit.
    static let pageSide: CGFloat = 1024

    private let pageView = CanvasPageView(frame: CGRect(x: 0, y: 0, width: CanvasScrollView.pageSide, height: CanvasScrollView.pageSide))
    private weak var controller: CanvasController?
    private var laidOutSize: CGSize = .zero

    var pencilOnly = false {
        didSet {
            guard pencilOnly != oldValue else { return }
            configureGestures()
        }
    }

    init(controller: CanvasController) {
        self.controller = controller
        super.init(frame: .zero)
        delegate = self
        backgroundColor = .clear
        showsHorizontalScrollIndicator = false
        showsVerticalScrollIndicator = false
        delaysContentTouches = false
        canCancelContentTouches = true
        bouncesZoom = true
        contentInsetAdjustmentBehavior = .never
        decelerationRate = .fast
        pageView.controller = controller
        addSubview(pageView)
        contentSize = pageView.frame.size
        configureGestures()
        if controller.session != nil { sessionDidLoad() }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    private func configureGestures() {
        let direct = NSNumber(value: UITouch.TouchType.direct.rawValue)
        let pencil = NSNumber(value: UITouch.TouchType.pencil.rawValue)
        let pointer = NSNumber(value: UITouch.TouchType.indirectPointer.rawValue)
        panGestureRecognizer.minimumNumberOfTouches = pencilOnly ? 1 : 2
        panGestureRecognizer.allowedTouchTypes = pencilOnly ? [direct, pointer] : [direct, pencil, pointer]
        pageView.pencilOnly = pencilOnly
    }

    // MARK: Layout

    override func layoutSubviews() {
        super.layoutSubviews()
        if bounds.size != laidOutSize, bounds.width > 0, bounds.height > 0 {
            laidOutSize = bounds.size
            let fit = fitScale
            let wasFitted = abs(zoomScale - minimumZoomScale) < 0.001
            minimumZoomScale = fit
            maximumZoomScale = max(fit * 6, 3)
            if wasFitted || zoomScale < fit {
                zoomScale = fit
            }
        }
        centerPage()
    }

    private var fitScale: CGFloat {
        let margin: CGFloat = 20
        let w = (bounds.width - margin * 2) / Self.pageSide
        let h = (bounds.height - margin * 2) / Self.pageSide
        return max(0.05, min(w, h))
    }

    private func centerPage() {
        let size = pageView.frame.size
        let x = max(0, (bounds.width - size.width) / 2)
        let y = max(0, (bounds.height - size.height) / 2)
        let inset = UIEdgeInsets(top: y, left: x, bottom: y, right: x)
        if contentInset != inset { contentInset = inset }
    }

    func viewForZooming(in scrollView: UIScrollView) -> UIView? { pageView }

    func scrollViewDidZoom(_ scrollView: UIScrollView) { centerPage() }

    // MARK: CanvasSurface

    func sessionDidLoad() {
        guard let session = controller?.session else { return }
        pageView.configure(for: session)
    }

    func refresh(_ rect: PixelRect) {
        pageView.refresh(rect)
    }

    func zoomToFit() {
        setZoomScale(minimumZoomScale, animated: true)
    }
}

/// The page itself: paint tiles composited by ColoringKit, line art on top.
final class CanvasPageView: UIView {
    weak var controller: CanvasController?
    var pencilOnly = false

    private static let tileSide = 256
    private var tiles: [CALayer] = []
    private var columns = 0
    private var canvasSize = 0
    private let lineArtLayer = CALayer()

    private var activeTouch: UITouch?
    private var touchStartInWindow: CGPoint = .zero
    private var isTap = true

    override init(frame: CGRect) {
        super.init(frame: frame)
        isMultipleTouchEnabled = true
        isExclusiveTouch = false
        backgroundColor = .white
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOpacity = 0.14
        layer.shadowRadius = 14
        layer.shadowOffset = CGSize(width: 0, height: 5)
        lineArtLayer.contentsGravity = .resize
        lineArtLayer.actions = ["contents": NSNull()]
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        layer.shadowPath = UIBezierPath(rect: bounds).cgPath
    }

    func configure(for session: ColoringSession) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for tile in tiles { tile.removeFromSuperlayer() }
        tiles.removeAll()
        canvasSize = session.size
        let side = Self.tileSide
        columns = (canvasSize + side - 1) / side
        let scale = bounds.width / CGFloat(canvasSize)
        for row in 0..<columns {
            for column in 0..<columns {
                let rect = tileRect(row: row, column: column)
                let tile = CALayer()
                tile.frame = CGRect(
                    x: CGFloat(rect.x) * scale,
                    y: CGFloat(rect.y) * scale,
                    width: CGFloat(rect.width) * scale,
                    height: CGFloat(rect.height) * scale
                )
                tile.contentsGravity = .resize
                tile.isOpaque = true
                tile.actions = ["contents": NSNull()]
                tile.contents = session.composeTile(rect)
                layer.addSublayer(tile)
                tiles.append(tile)
            }
        }
        lineArtLayer.frame = bounds
        lineArtLayer.contents = session.lineArtImage
        lineArtLayer.removeFromSuperlayer()
        layer.addSublayer(lineArtLayer)
        CATransaction.commit()
    }

    private func tileRect(row: Int, column: Int) -> PixelRect {
        let side = Self.tileSide
        return PixelRect(x: column * side, y: row * side, width: side, height: side)
            .clamped(width: canvasSize, height: canvasSize)
    }

    func refresh(_ rect: PixelRect) {
        guard let session = controller?.session, columns > 0 else { return }
        let dirty = rect.clamped(width: canvasSize, height: canvasSize)
        guard !dirty.isEmpty else { return }
        let side = Self.tileSide
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for row in (dirty.y / side)...((dirty.maxY - 1) / side) {
            for column in (dirty.x / side)...((dirty.maxX - 1) / side) {
                tiles[row * columns + column].contents = session.composeTile(tileRect(row: row, column: column))
            }
        }
        CATransaction.commit()
    }

    // MARK: Touches

    private func canvasPoint(_ touch: UITouch) -> CGPoint {
        let p = touch.location(in: self)
        let scale = CGFloat(canvasSize) / max(bounds.width, 1)
        return CGPoint(x: p.x * scale, y: p.y * scale)
    }

    private func pressure(_ touch: UITouch) -> CGFloat {
        guard touch.type == .pencil, touch.maximumPossibleForce > 0 else { return 0.5 }
        // A relaxed Pencil grip reads about a quarter of the maximum force.
        return min(1, touch.force / (touch.maximumPossibleForce * 0.45))
    }

    private func canDraw(with touch: UITouch) -> Bool {
        !pencilOnly || touch.type == .pencil
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard activeTouch == nil, canvasSize > 0, let controller,
            let touch = touches.first(where: canDraw)
        else { return }
        activeTouch = touch
        touchStartInWindow = touch.location(in: nil)
        isTap = true
        controller.touchBegan(at: canvasPoint(touch), pressure: pressure(touch))
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let touch = activeTouch, touches.contains(touch), let controller else { return }
        if isTap {
            let now = touch.location(in: nil)
            if hypot(now.x - touchStartInWindow.x, now.y - touchStartInWindow.y) > 14 { isTap = false }
        }
        let samples = event?.coalescedTouches(for: touch) ?? [touch]
        controller.touchMoved(samples.map { StrokePoint(canvasPoint($0), pressure: pressure($0)) })
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let touch = activeTouch, touches.contains(touch), let controller else { return }
        activeTouch = nil
        controller.touchEnded(at: canvasPoint(touch), isTap: isTap)
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let touch = activeTouch, touches.contains(touch), let controller else { return }
        activeTouch = nil
        controller.touchCancelled()
    }
}
