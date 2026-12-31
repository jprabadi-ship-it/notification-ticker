import XCTest
@testable import NotificationTicker

final class EarthquakeProximityTests: XCTestCase {
    private let tokyo = GeoPoint(latitude: 35.6812, longitude: 139.7671)!

    func testParsesJMACoordinate() {
        let point = GeoPoint.parseISO6709("+39.3+140.7-10000/")
        XCTAssertEqual(point?.latitude, 39.3)
        XCTAssertEqual(point?.longitude, 140.7)
        XCTAssertEqual(GeoPoint.parseISO6709("-12.5+140.0/")?.latitude, -12.5)
        // 震源要素不明のときは中身が空。
        XCTAssertNil(GeoPoint.parseISO6709(""))
        XCTAssertNil(GeoPoint.parseISO6709("不明"))
    }

    func testRejectsOutOfRangeCoordinates() {
        // P2PQuake は不明な緯度経度を -200 で送る。
        XCTAssertNil(GeoPoint(latitude: -200, longitude: -200))
    }

    func testDistanceIsRoughlyRight() {
        let osaka = GeoPoint(latitude: 34.6937, longitude: 135.5023)!
        let km = tokyo.distanceKm(to: osaka)
        XCTAssertEqual(km, 403, accuracy: 15)
        XCTAssertEqual(tokyo.distanceKm(to: tokyo), 0, accuracy: 0.001)
    }

    func testFiltersByRadius() {
        let chibaEast = GeoPoint(latitude: 35.7, longitude: 140.7)!   // 約85km
        let hokkaidoEast = GeoPoint(latitude: 43.7, longitude: 147.2)! // 約1000km
        XCTAssertTrue(EarthquakeProximity.isWithin(radiusKm: 200, epicenter: chibaEast, origin: tokyo))
        XCTAssertFalse(EarthquakeProximity.isWithin(radiusKm: 200, epicenter: hokkaidoEast, origin: tokyo))
        // 半径 0 は絞らない。
        XCTAssertTrue(EarthquakeProximity.isWithin(radiusKm: 0, epicenter: hokkaidoEast, origin: tokyo))
    }

    func testUnknownPositionsAreShown() {
        let far = GeoPoint(latitude: 26.2, longitude: 127.7)!
        XCTAssertTrue(EarthquakeProximity.isWithin(radiusKm: 200, epicenter: nil, origin: tokyo))
        XCTAssertTrue(EarthquakeProximity.isWithin(radiusKm: 200, epicenter: far, origin: nil))
    }

    func testJMAReportCarriesEpicenter() {
        let xml = """
        <Report xmlns="http://xml.kishou.go.jp/jmaxml1/" xmlns:jmx_eb="http://xml.kishou.go.jp/jmaxml1/elementBasis1/">
          <Head xmlns="http://xml.kishou.go.jp/jmaxml1/informationBasis1/"><EventID>event-3</EventID></Head>
          <Body xmlns="http://xml.kishou.go.jp/jmaxml1/body/seismology1/">
            <Earthquake><Hypocenter><Area><Name>岩手県内陸南部</Name>
              <jmx_eb:Coordinate description="北緯３９．３度　東経１４０．７度　深さ　１０ｋｍ">+39.3+140.7-10000/</jmx_eb:Coordinate>
              <jmx_eb:Coordinate description="北緯３９．３度　東経１４０．７度　深さ　１０ｋｍ" datum="日本測地系">+39.2+140.8-10000/</jmx_eb:Coordinate>
            </Area></Hypocenter><jmx_eb:Magnitude>4.6</jmx_eb:Magnitude></Earthquake>
            <Intensity><Observation><MaxInt>4</MaxInt></Observation></Intensity>
          </Body>
        </Report>
        """
        let report = JMAEarthquakeXMLParser.parse(data: Data(xml.utf8))
        XCTAssertEqual(report?.epicenter, GeoPoint(latitude: 39.3, longitude: 140.7))
    }

    func testJMAReportWithoutCoordinateHasNoEpicenter() {
        let xml = """
        <Report xmlns="http://xml.kishou.go.jp/jmaxml1/">
          <Body xmlns="http://xml.kishou.go.jp/jmaxml1/body/seismology1/">
            <Earthquake><Hypocenter><Area><Name>震源要素不明</Name></Area></Hypocenter></Earthquake>
            <Intensity><Observation><MaxInt>3</MaxInt></Observation></Intensity>
          </Body>
        </Report>
        """
        let report = JMAEarthquakeXMLParser.parse(data: Data(xml.utf8))
        XCTAssertNotNil(report)
        XCTAssertNil(report?.epicenter)
    }

    func testEEWReportCarriesEpicenter() {
        let json = """
        {"code":556,"cancelled":false,"issue":{"eventId":"e1","serial":"1"},
         "earthquake":{"hypocenter":{"name":"北海道東方沖","latitude":43.7,"longitude":147.2,"depth":10,"magnitude":7.1}},
         "areas":[]}
        """
        XCTAssertEqual(EEWReport.parse(data: Data(json.utf8))?.epicenter, GeoPoint(latitude: 43.7, longitude: 147.2))

        let unknown = """
        {"code":556,"cancelled":false,"issue":{"eventId":"e2","serial":"1"},
         "earthquake":{"hypocenter":{"name":"","latitude":-200,"longitude":-200,"magnitude":-1}},
         "areas":[]}
        """
        XCTAssertNil(EEWReport.parse(data: Data(unknown.utf8))?.epicenter)
    }

    func testRadiusSliderValuesSnapToStepsWithinRange() {
        XCTAssertEqual(EarthquakeRadiusMapController.clamp(204), 200)
        XCTAssertEqual(EarthquakeRadiusMapController.clamp(206), 210)
        XCTAssertEqual(EarthquakeRadiusMapController.clamp(5), EarthquakeRadiusMapController.minimumKm)
        XCTAssertEqual(EarthquakeRadiusMapController.clamp(5000), EarthquakeRadiusMapController.maximumKm)
    }
}
