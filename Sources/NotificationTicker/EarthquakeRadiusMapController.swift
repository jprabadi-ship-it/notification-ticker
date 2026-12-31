import AppKit
import MapKit

/// 「震源の範囲」を押したときに出る小窓。日本地図に現在地からの円を描き、スライダーで半径を変える。
final class EarthquakeRadiusMapController: NSViewController, MKMapViewDelegate {
    static let minimumKm = 30
    static let maximumKm = 1000
    static let stepKm = 10

    /// 半径が決まったとき（スライダーを離した・「距離で絞らない」を切り替えた）に呼ぶ。0 は絞らない。
    var onCommit: ((Int) -> Void)?

    private let mapView = MKMapView()
    private let slider = NSSlider(value: 200, minValue: Double(minimumKm), maxValue: Double(maximumKm), target: nil, action: nil)
    private let valueLabel = NSTextField(labelWithString: "")
    private let noFilterCheckbox = NSButton(checkboxWithTitle: "距離で絞らない", target: nil, action: nil)
    private let noteLabel = NSTextField(wrappingLabelWithString: "")

    private var origin: GeoPoint?
    private var originNote = ""
    private var radiusKm = 200
    private var noFilter = false
    private var circle: MKCircle?
    private var pin: MKPointAnnotation?

    /// 日本全体（与那国〜択捉、沖ノ鳥島〜宗谷）が入る範囲。
    private static let japanRect: MKMapRect = {
        let a = MKMapPoint(CLLocationCoordinate2D(latitude: 45.8, longitude: 122.8))
        let b = MKMapPoint(CLLocationCoordinate2D(latitude: 24.0, longitude: 146.0))
        return MKMapRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y))
    }()

    override func loadView() {
        mapView.delegate = self
        mapView.mapType = .mutedStandard
        mapView.showsCompass = false
        mapView.showsZoomControls = true
        mapView.isRotateEnabled = false
        mapView.isPitchEnabled = false
        mapView.translatesAutoresizingMaskIntoConstraints = false

        slider.target = self
        slider.action = #selector(sliderMoved(_:))
        slider.isContinuous = true
        slider.translatesAutoresizingMaskIntoConstraints = false
        valueLabel.font = .monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .medium)
        valueLabel.alignment = .right
        valueLabel.setContentHuggingPriority(.required, for: .horizontal)
        noFilterCheckbox.target = self
        noFilterCheckbox.action = #selector(noFilterToggled(_:))
        noteLabel.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        noteLabel.textColor = .secondaryLabelColor

        let sliderRow = NSStackView(views: [slider, valueLabel])
        sliderRow.orientation = .horizontal
        sliderRow.spacing = 8
        let stack = NSStackView(views: [mapView, sliderRow, noFilterCheckbox, noteLabel])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        stack.edgeInsets = NSEdgeInsets(top: 12, left: 12, bottom: 12, right: 12)
        stack.translatesAutoresizingMaskIntoConstraints = false

        let container = NSView()
        container.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            stack.topAnchor.constraint(equalTo: container.topAnchor),
            stack.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            mapView.widthAnchor.constraint(equalToConstant: 300),
            mapView.heightAnchor.constraint(equalToConstant: 300),
            sliderRow.widthAnchor.constraint(equalTo: mapView.widthAnchor),
            valueLabel.widthAnchor.constraint(greaterThanOrEqualToConstant: 70),
            noteLabel.widthAnchor.constraint(equalTo: mapView.widthAnchor)
        ])
        view = container
    }

    /// 小窓を開く直前に、いまの設定と基準点を渡す。
    func configure(radiusKm: Int, origin: GeoPoint?, originNote: String) {
        _ = view
        self.origin = origin
        self.originNote = originNote
        noFilter = radiusKm <= 0
        self.radiusKm = radiusKm > 0 ? Self.clamp(radiusKm) : 200
        slider.integerValue = self.radiusKm
        noFilterCheckbox.state = noFilter ? .on : .off
        refresh(fitMap: true)
    }

    /// 開いている間に基準点が取れた・変わったとき。
    func updateOrigin(_ origin: GeoPoint?, note: String) {
        guard isViewLoaded else { return }
        let changed = origin != self.origin
        self.origin = origin
        originNote = note
        refresh(fitMap: changed)
    }

    static func clamp(_ km: Int) -> Int {
        let stepped = Int((Double(km) / Double(stepKm)).rounded()) * stepKm
        return min(max(stepped, minimumKm), maximumKm)
    }

    @objc private func sliderMoved(_ sender: NSSlider) {
        radiusKm = Self.clamp(sender.integerValue)
        refresh(fitMap: false)
        // 動かしている間は円だけ変え、離したときに保存する（ドラッグのたびに設定を書かない）。
        let type = NSApp.currentEvent?.type
        if type == .leftMouseUp || type == .keyDown || type == nil {
            onCommit?(radiusKm)
        }
    }

    @objc private func noFilterToggled(_ sender: NSButton) {
        noFilter = sender.state == .on
        refresh(fitMap: true)
        onCommit?(noFilter ? 0 : radiusKm)
    }

    private func refresh(fitMap: Bool) {
        slider.isEnabled = !noFilter
        valueLabel.stringValue = noFilter ? "—" : "\(radiusKm)km"
        valueLabel.textColor = noFilter ? .secondaryLabelColor : .labelColor

        if let circle { mapView.removeOverlay(circle) }
        if let pin { mapView.removeAnnotation(pin) }
        circle = nil
        pin = nil

        if let origin {
            let center = CLLocationCoordinate2D(latitude: origin.latitude, longitude: origin.longitude)
            let point = MKPointAnnotation()
            point.coordinate = center
            point.title = "基準"
            mapView.addAnnotation(point)
            pin = point
            if !noFilter {
                let overlay = MKCircle(center: center, radius: Double(radiusKm) * 1000)
                mapView.addOverlay(overlay)
                circle = overlay
            }
        }

        if noFilter {
            noteLabel.stringValue = "距離では絞らず、すべての地震の知らせを出します。"
        } else if origin == nil {
            noteLabel.stringValue = "\(originNote)\n基準の場所が分からない間は、すべての地震の知らせを出します。"
        } else {
            noteLabel.stringValue = "\(originNote)\n円の中に震央がある地震だけを知らせます。震源が分からない報は出します。"
        }

        if fitMap {
            var rect = Self.japanRect
            if let circle { rect = rect.union(circle.boundingMapRect) }
            mapView.setVisibleMapRect(rect, edgePadding: NSEdgeInsets(top: 8, left: 8, bottom: 8, right: 8), animated: false)
        }
    }

    func mapView(_ mapView: MKMapView, rendererFor overlay: MKOverlay) -> MKOverlayRenderer {
        guard let circle = overlay as? MKCircle else { return MKOverlayRenderer(overlay: overlay) }
        let renderer = MKCircleRenderer(circle: circle)
        renderer.fillColor = NSColor.systemRed.withAlphaComponent(0.15)
        renderer.strokeColor = NSColor.systemRed.withAlphaComponent(0.8)
        renderer.lineWidth = 1.5
        return renderer
    }
}
