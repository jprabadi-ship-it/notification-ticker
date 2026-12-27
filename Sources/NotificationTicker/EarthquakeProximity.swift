import AppKit
import CoreLocation
import Foundation

/// 緯度・経度（度）。震源と現在地の距離を測るために使う。
struct GeoPoint: Equatable, Codable {
    let latitude: Double
    let longitude: Double

    init?(latitude: Double, longitude: Double) {
        guard (-90...90).contains(latitude), (-180...180).contains(longitude) else { return nil }
        self.latitude = latitude
        self.longitude = longitude
    }

    /// 気象庁 XML の `jmx_eb:Coordinate`（ISO 6709、例 "+35.7+139.8-10000/"）を読む。
    /// 震源要素不明のときは中身が空なので nil。
    static func parseISO6709(_ text: String) -> GeoPoint? {
        let pattern = #"^([+-]\d+(?:\.\d+)?)([+-]\d+(?:\.\d+)?)"#
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: trimmed, range: NSRange(trimmed.startIndex..., in: trimmed)),
              let latRange = Range(match.range(at: 1), in: trimmed),
              let lonRange = Range(match.range(at: 2), in: trimmed),
              let latitude = Double(trimmed[latRange]),
              let longitude = Double(trimmed[lonRange]) else { return nil }
        return GeoPoint(latitude: latitude, longitude: longitude)
    }

    /// 地表に沿った距離（km）。日本の範囲なら球で近似して十分。
    func distanceKm(to other: GeoPoint) -> Double {
        let radius = 6371.0
        let lat1 = latitude * .pi / 180
        let lat2 = other.latitude * .pi / 180
        let dLat = lat2 - lat1
        let dLon = (other.longitude - longitude) * .pi / 180
        let a = sin(dLat / 2) * sin(dLat / 2) + cos(lat1) * cos(lat2) * sin(dLon / 2) * sin(dLon / 2)
        return 2 * radius * atan2(sqrt(a), sqrt(1 - a))
    }
}

enum EarthquakeProximity {
    /// 半径の選択肢（km）。0 は「距離で絞らない」。
    static let selectableRadiiKm = [100, 200, 300, 500, 0]

    /// 震源が半径の内側か。震源か現在地が分からないとき、半径が 0 のときは、
    /// 見逃さないほうを選んで通す。
    static func isWithin(radiusKm: Int, epicenter: GeoPoint?, origin: GeoPoint?) -> Bool {
        guard radiusKm > 0, let epicenter, let origin else { return true }
        return epicenter.distanceKm(to: origin) <= Double(radiusKm)
    }
}

/// 地震を絞り込む基準の地点。Mac の位置情報を優先し、使えなければ設定の「自分の地点」を
/// 緯度経度に直したものを使う。メインスレッドで使う。
final class CurrentLocationProvider: NSObject, CLLocationManagerDelegate {
    enum Source: Equatable {
        case device
        case registeredArea(String)
    }

    var onChange: (() -> Void)?
    private(set) var point: GeoPoint?
    private(set) var source: Source?

    private let manager = CLLocationManager()
    private let geocoder = CLGeocoder()
    private let defaults = UserDefaults.standard
    private let lastDeviceKey = "earthquakeLastDeviceLocation"
    private let geocodedAreaKey = "earthquakeGeocodedArea"
    private var areaName: String?
    private var refreshTimer: Timer?
    private var wakeObserver: NSObjectProtocol?
    private var isRunning = false

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyKilometer
    }

    /// 位置情報の利用を始める。`areaName` は位置情報が使えないときの代わり。
    func start(areaName: String?) {
        // 設定を変えるたびに呼ばれるので、地点名が同じなら取り直さない。
        if isRunning, areaName == self.areaName { return }
        self.areaName = areaName
        if !isRunning {
            isRunning = true
            // 前回取れた位置を先に使い、起動直後の地震も絞り込めるようにする。
            if let saved = loadDevicePoint() { update(point: saved, source: .device) }
            requestAuthorizationIfNeeded()
            refreshTimer = Timer.scheduledTimer(withTimeInterval: 30 * 60, repeats: true) { [weak self] _ in
                self?.refresh()
            }
            wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
                forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
            ) { [weak self] _ in self?.refresh() }
        }
        refresh()
    }

    func stop() {
        isRunning = false
        refreshTimer?.invalidate()
        refreshTimer = nil
        if let wakeObserver { NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver) }
        wakeObserver = nil
    }

    /// 設定画面に出す説明。
    var statusText: String {
        switch source {
        case .device: return "基準: Mac の現在地"
        case .registeredArea(let name): return "基準: \(name)（位置情報が使えないため）"
        case nil:
            return isAuthorized || manager.authorizationStatus == .notDetermined
                ? "基準: 現在地を取得中"
                : "基準なし（位置情報が許可されていません）"
        }
    }

    private var isAuthorized: Bool {
        switch manager.authorizationStatus {
        case .authorizedAlways, .authorizedWhenInUse: return true
        default: return false
        }
    }

    private func requestAuthorizationIfNeeded() {
        if manager.authorizationStatus == .notDetermined {
            manager.requestWhenInUseAuthorization()
        }
    }

    private func refresh() {
        guard isRunning else { return }
        if isAuthorized, CLLocationManager.locationServicesEnabled() {
            manager.requestLocation()
        } else {
            useRegisteredArea()
        }
    }

    private func useRegisteredArea() {
        // 位置情報で取れた値があるあいだは、それを使い続ける（許可を外したら下で消す）。
        if source == .device, isAuthorized { return }
        guard let name = areaName?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty else {
            update(point: nil, source: nil)
            return
        }
        if let cached = defaults.dictionary(forKey: geocodedAreaKey),
           cached["name"] as? String == name,
           let lat = cached["latitude"] as? Double, let lon = cached["longitude"] as? Double,
           let point = GeoPoint(latitude: lat, longitude: lon) {
            update(point: point, source: .registeredArea(name))
            return
        }
        guard !geocoder.isGeocoding else { return }
        geocoder.geocodeAddressString(name) { [weak self] placemarks, _ in
            DispatchQueue.main.async {
                guard let self, self.isRunning,
                      let coordinate = placemarks?.first?.location?.coordinate,
                      let point = GeoPoint(latitude: coordinate.latitude, longitude: coordinate.longitude) else { return }
                self.defaults.set(
                    ["name": name, "latitude": point.latitude, "longitude": point.longitude],
                    forKey: self.geocodedAreaKey
                )
                if self.source != .device { self.update(point: point, source: .registeredArea(name)) }
            }
        }
    }

    private func update(point: GeoPoint?, source: Source?) {
        let changed = point != self.point || source != self.source
        self.point = point
        self.source = source
        if changed { onChange?() }
    }

    private func loadDevicePoint() -> GeoPoint? {
        guard let saved = defaults.dictionary(forKey: lastDeviceKey),
              let lat = saved["latitude"] as? Double, let lon = saved["longitude"] as? Double else { return nil }
        return GeoPoint(latitude: lat, longitude: lon)
    }

    // MARK: CLLocationManagerDelegate

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            if !self.isAuthorized, self.source == .device {
                self.defaults.removeObject(forKey: self.lastDeviceKey)
                self.update(point: nil, source: nil)
            }
            self.refresh()
            self.onChange?()
        }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let coordinate = locations.last?.coordinate,
              let point = GeoPoint(latitude: coordinate.latitude, longitude: coordinate.longitude) else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.defaults.set(["latitude": point.latitude, "longitude": point.longitude], forKey: self.lastDeviceKey)
            self.update(point: point, source: .device)
        }
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        DispatchQueue.main.async { [weak self] in
            guard let self, self.source != .device else { return }
            self.useRegisteredArea()
        }
    }
}
