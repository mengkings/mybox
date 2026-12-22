import SwiftUI
import AVKit
import Darwin

/// AirPlay 路由选择器（系统按钮，白色图标适配深色控制栏）。
/// tvOS 无 AVRoutePickerView（Apple TV 本身就是接收端），只留图标占位，
/// 投屏页在 tvOS 只显示 DLNA 列表。
#if os(tvOS)
struct AirPlayRoutePicker: View {
    var body: some View {
        Image(systemName: "airplayvideo").foregroundColor(.gray)
    }
}
#else
struct AirPlayRoutePicker: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let v = AVRoutePickerView()
        v.tintColor = .white
        v.activeTintColor = .systemBlue
        v.prioritizesVideoDevices = true
        return v
    }
    func updateUIView(_ uiView: AVRoutePickerView, context: Context) {}
}
#endif

struct DLNADevice: Identifiable {
    let id: String          // LOCATION
    let name: String
    let controlURL: URL
}

/// DLNA 投屏：SSDP 搜索 MediaRenderer，SOAP SetAVTransportURI + Play 投送当前地址。
enum DLNACaster {
    static func discover() async -> [DLNADevice] {
        let locations = await Task.detached(priority: .userInitiated) { ssdpSearch() }.value
        var devices: [DLNADevice] = []
        for loc in locations {
            if let d = await describe(location: loc) { devices.append(d) }
        }
        return devices
    }

    /// M-SEARCH 组播，收集 LOCATION（3 秒窗口）
    private static func ssdpSearch() -> [String] {
        let fd = socket(AF_INET, SOCK_DGRAM, 0)
        guard fd >= 0 else { return [] }
        defer { close(fd) }
        var tv = timeval(tv_sec: 1, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        var ttl: Int32 = 2
        setsockopt(fd, IPPROTO_IP, IP_MULTICAST_TTL, &ttl, socklen_t(MemoryLayout<Int32>.size))

        let msg = "M-SEARCH * HTTP/1.1\r\nHOST: 239.255.255.250:1900\r\n" +
            "MAN: \"ssdp:discover\"\r\nMX: 2\r\n" +
            "ST: urn:schemas-upnp-org:device:MediaRenderer:1\r\n\r\n"
        var addr = sockaddr_in()
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = in_port_t(1900).bigEndian
        addr.sin_addr.s_addr = inet_addr("239.255.255.250")
        let bytes = Array(msg.utf8)
        for _ in 0..<2 {
            _ = withUnsafePointer(to: &addr) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    sendto(fd, bytes, bytes.count, 0, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
                }
            }
        }
        var found: [String] = []
        let deadline = Date().addingTimeInterval(3)
        var buf = [UInt8](repeating: 0, count: 4096)
        while Date() < deadline {
            let n = recv(fd, &buf, buf.count, 0)
            if n <= 0 { continue }
            let text = String(decoding: buf[0..<n], as: UTF8.self)
            for line in text.components(separatedBy: "\r\n") {
                let parts = line.split(separator: ":", maxSplits: 1)
                if parts.count == 2,
                   parts[0].trimmingCharacters(in: .whitespaces).lowercased() == "location" {
                    let loc = parts[1].trimmingCharacters(in: .whitespaces)
                    if !found.contains(loc) { found.append(loc) }
                }
            }
        }
        return found
    }

    /// 拉设备描述 XML，取 friendlyName 与 AVTransport controlURL
    private static func describe(location: String) async -> DLNADevice? {
        guard let url = URL(string: location),
              let (data, _) = try? await URLSession.shared.data(from: url),
              let xml = String(data: data, encoding: .utf8) else { return nil }
        func tag(_ name: String, in s: String) -> String? {
            guard let a = s.range(of: "<\(name)>"),
                  let b = s.range(of: "</\(name)>", range: a.upperBound..<s.endIndex)
            else { return nil }
            return String(s[a.upperBound..<b.lowerBound])
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
        // 找 AVTransport 服务块里的 controlURL
        var control: String?
        for chunk in xml.components(separatedBy: "<service>") where chunk.contains("AVTransport") {
            control = tag("controlURL", in: chunk)
            if control != nil { break }
        }
        guard let control, let controlURL = URL(string: control, relativeTo: url)?.absoluteURL
        else { return nil }
        return DLNADevice(id: location,
                          name: tag("friendlyName", in: xml) ?? "DLNA 设备",
                          controlURL: controlURL)
    }

    static func cast(device: DLNADevice, mediaURL: URL, title: String) async -> Bool {
        let esc = { (s: String) in
            s.replacingOccurrences(of: "&", with: "&amp;")
             .replacingOccurrences(of: "<", with: "&lt;")
             .replacingOccurrences(of: ">", with: "&gt;")
             .replacingOccurrences(of: "\"", with: "&quot;")
        }
        let meta = "&lt;DIDL-Lite xmlns=&quot;urn:schemas-upnp-org:metadata-1-0/DIDL-Lite/&quot; " +
            "xmlns:dc=&quot;http://purl.org/dc/elements/1.1/&quot; " +
            "xmlns:upnp=&quot;urn:schemas-upnp-org:metadata-1-0/upnp/&quot;&gt;" +
            "&lt;item id=&quot;0&quot; parentID=&quot;-1&quot; restricted=&quot;1&quot;&gt;" +
            "&lt;dc:title&gt;\(esc(title))&lt;/dc:title&gt;" +
            "&lt;upnp:class&gt;object.item.videoItem&lt;/upnp:class&gt;" +
            "&lt;res protocolInfo=&quot;http-get:*:video/*:*&quot;&gt;\(esc(mediaURL.absoluteString))&lt;/res&gt;" +
            "&lt;/item&gt;&lt;/DIDL-Lite&gt;"
        let setURI = soap(action: "SetAVTransportURI", body:
            "<InstanceID>0</InstanceID><CurrentURI>\(esc(mediaURL.absoluteString))</CurrentURI>" +
            "<CurrentURIMetaData>\(meta)</CurrentURIMetaData>")
        guard await post(device: device, action: "SetAVTransportURI", body: setURI) else { return false }
        let play = soap(action: "Play", body: "<InstanceID>0</InstanceID><Speed>1</Speed>")
        return await post(device: device, action: "Play", body: play)
    }

    private static func soap(action: String, body: String) -> String {
        "<?xml version=\"1.0\" encoding=\"utf-8\"?>" +
        "<s:Envelope xmlns:s=\"http://schemas.xmlsoap.org/soap/envelope/\" " +
        "s:encodingStyle=\"http://schemas.xmlsoap.org/soap/encoding/\">" +
        "<s:Body><u:\(action) xmlns:u=\"urn:schemas-upnp-org:service:AVTransport:1\">" +
        body + "</u:\(action)></s:Body></s:Envelope>"
    }

    private static func post(device: DLNADevice, action: String, body: String) async -> Bool {
        var req = URLRequest(url: device.controlURL, timeoutInterval: 8)
        req.httpMethod = "POST"
        req.setValue("text/xml; charset=\"utf-8\"", forHTTPHeaderField: "Content-Type")
        req.setValue("\"urn:schemas-upnp-org:service:AVTransport:1#\(action)\"",
                     forHTTPHeaderField: "SOAPACTION")
        req.httpBody = Data(body.utf8)
        guard let (_, resp) = try? await URLSession.shared.data(for: req),
              let code = (resp as? HTTPURLResponse)?.statusCode else { return false }
        return (200..<300).contains(code)
    }
}

/// 投屏弹窗：AirPlay 系统选择 + DLNA 设备列表
struct CastSheet: View {
    let mediaURL: URL?
    let title: String
    @State private var devices: [DLNADevice] = []
    @State private var searching = true
    @State private var status: String?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                if !MBPlatform.isTV {
                    Section("AirPlay") {
                        HStack {
                            Text("隔空播放")
                            Spacer()
                            AirPlayRoutePicker().frame(width: 44, height: 32)
                        }
                    }
                }
                Section("DLNA 电视/盒子") {
                    if searching {
                        HStack { ProgressView(); Text("正在搜索同一 Wi-Fi 下的设备…") }
                    } else if devices.isEmpty {
                        Text("没搜到 DLNA 设备（确认电视已开 DLNA/多屏互动且同一 Wi-Fi）")
                            .foregroundColor(.secondary)
                    }
                    ForEach(devices) { d in
                        Button {
                            Task {
                                guard let mediaURL else { status = "当前没有可投送的地址"; return }
                                status = "正在投送到 \(d.name)…"
                                let ok = await DLNACaster.cast(device: d, mediaURL: mediaURL, title: title)
                                status = ok ? "已投送到 \(d.name)" : "投送失败（设备拒绝或地址不可达）"
                            }
                        } label: {
                            Label(d.name, systemImage: "tv")
                        }
                    }
                }
                if let status {
                    Section { Text(status).foregroundColor(.secondary) }
                }
            }
            .navigationTitle("投屏").mbInlineTitle()
            .toolbar {
                ToolbarItem(placement: .mbTopTrailing) {
                    Button("完成") { dismiss() }
                }
                ToolbarItem(placement: .mbTopLeading) {
                    Button("重新搜索") { Task { await search() } }
                }
            }
            .task { await search() }
        }
        .mbDetents([.medium, .large])
    }

    private func search() async {
        searching = true
        devices = await DLNACaster.discover()
        searching = false
    }
}
