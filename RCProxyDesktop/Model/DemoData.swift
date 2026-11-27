//
//  DemoData.swift
//  RCProxy Desktop
//
//  Sample content, for SwiftUI previews and for trying the app without any device:
//  launch it with the `-demo YES` argument.
//

import Foundation
import RCProxyCore

enum DemoData {

    static let device = RemoteDeviceInfo(
        id: "demo-apple-tv",
        name: "Living Room",
        model: "Apple TV",
        systemName: "tvOS",
        systemVersion: "18.2",
        appName: "Demo App",
        appIdentifier: "com.example.demo",
        appVersion: "2.4 (310)",
        libraryVersion: "4.1.0",
        isSimulator: false
    )

    static let phone = RemoteBrowser.Device(
        id: "demo-iphone",
        name: "iPhone 17",
        appName: "Demo App",
        systemName: "iOS",
        model: "iPhone"
    )

    static var requests: [RequestItem] {
        let start = Date().addingTimeInterval(-90)
        let jsonHeaders = [
            "Content-Type": "application/json; charset=utf-8",
            "Cache-Control": "max-age=60, private",
            "Server": "nginx",
            "X-Request-Id": "5f0c7a52-9d1c-4f0e-a1c6-0f3b8c6d2e11",
            "Strict-Transport-Security": "max-age=31536000; includeSubDomains"
        ]
        let requestHeaders = [
            "Accept": "application/json",
            "Accept-Language": "en-US,en;q=0.9",
            "Authorization": "Bearer eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJzdWIiOiI0MiIsIm5hbWUiOiJEZW1vIn0.Q0w8S1c3bG9yZW1pcHN1bQ",
            "User-Agent": "DemoApp/2.4 (AppleTV; tvOS 18.2)"
        ]

        func item(
            _ index: Int,
            _ method: String,
            _ url: String,
            status: Int,
            duration: TimeInterval?,
            requestBody: String? = nil,
            responseBody: String? = nil,
            error: String? = nil
        ) -> RequestItem {
            var headers = requestHeaders
            if requestBody != nil { headers["Content-Type"] = "application/json" }
            return RequestItem(
                id: "demo-\(index)",
                date: start.addingTimeInterval(Double(index) * 7.3),
                fullURL: url,
                method: method,
                requestHeaders: headers,
                requestBodyData: requestBody.map { Data($0.utf8) },
                responseHeaders: status == 0 ? [:] : jsonHeaders,
                responseBodyData: responseBody.map { Data($0.utf8) },
                statusCode: status,
                cURL: "curl -X \(method) '\(url)' -H 'Accept: application/json'",
                duration: duration,
                errorDescription: error
            )
        }

        return [
            item(1, "GET", "https://api.example.com/v3/config?platform=tvos&version=2.4", status: 200, duration: 0.142,
                 responseBody: #"{"features":{"dvr":true,"multiview":false,"maxStreams":3},"minimumVersion":"2.0","endpoints":{"api":"https://api.example.com/v3","images":"https://img.example.com"}}"#),
            item(2, "POST", "https://api.example.com/v3/session", status: 201, duration: 0.318,
                 requestBody: #"{"device":"appletv","locale":"en_US","credentials":{"user":"demo@example.com","password":"••••••••"}}"#,
                 responseBody: #"{"token":"eyJhbGciOiJIUzI1NiJ9.demo","expiresIn":3600,"user":{"id":42,"name":"Demo User","plan":"pro","profiles":[{"id":1,"name":"Main","kids":false},{"id":2,"name":"Kids","kids":true}]}}"#),
            item(3, "GET", "https://api.example.com/v3/home?page=1&limit=20&sort=popularity&region=FR&lang=en&include=live,vod&profile=1", status: 200, duration: 0.521,
                 responseBody: #"{"count":3,"next":null,"sections":[{"id":"live","title":"Live now","items":[{"id":101,"title":"Morning News","channel":"News 24","live":true,"rating":4.5,"tags":["news","live"],"image":null},{"id":102,"title":"Champions Cup: Semi-final","channel":"Sport 1","live":true,"rating":4.9,"tags":["sport","football"],"image":"https://img.example.com/102.jpg"}]},{"id":"continue","title":"Continue watching","items":[{"id":201,"title":"The Long Road, episode 4","progress":0.62,"duration":3120,"tags":[]}]},{"id":"empty","title":"Recommended","items":[]}]}"#),
            item(4, "GET", "https://img.example.com/posters/102.jpg?width=600", status: 304, duration: 0.048),
            item(5, "GET", "https://api.example.com/v3/programs/9999", status: 404, duration: 0.097,
                 responseBody: #"{"error":{"code":"not_found","message":"Program 9999 does not exist."}}"#),
            item(6, "PUT", "https://api.example.com/v3/profiles/1/preferences", status: 500, duration: 1.204,
                 requestBody: #"{"subtitles":"fr","audio":"en","autoplay":true}"#,
                 responseBody: "<html><body><h1>500 Internal Server Error</h1></body></html>"),
            item(7, "GET", "https://stats.example.com/collect?event=play&program=102", status: 0, duration: 15.0,
                 error: "The request timed out."),
            item(8, "GET", "https://api.example.com/v3/epg?from=2026-11-26T00:00:00Z&to=2026-11-26T06:00:00Z", status: 0, duration: nil)
        ]
    }
}

extension AppModel {

    /// Fills the app with sample content.
    func loadDemoData() {
        handleDemo(RemoteBrowser.Device(
            id: DemoData.device.id,
            name: DemoData.device.name,
            appName: DemoData.device.appName,
            systemName: DemoData.device.systemName,
            model: DemoData.device.model
        ), info: DemoData.device, requests: DemoData.requests)
        handleDemo(DemoData.phone, info: nil, requests: [])
        if let device = devices.first(where: { $0.id == DemoData.device.id }) {
            device.setNote(.mocked(rule: "Home, empty"), for: "demo-3")
            device.setNote(.modified(rule: "Staging", sentTo: "https://staging.example.com/v3/session"), for: "demo-2")
        }
        selectedDeviceID = DemoData.device.id
        selectedRequestID = UserDefaults.standard.string(forKey: "demoRequest") ?? "demo-3"
    }
}
