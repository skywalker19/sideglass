import Foundation

struct PanelPlacement: Codable {
    let leading: CGFloat
    let top: CGFloat
    let size: CGSize
    let displayID: String?

    init(frame: CGRect, in workArea: CGRect, displayID: String?) {
        leading = frame.minX - workArea.minX
        top = workArea.maxY - frame.maxY
        size = frame.size
        self.displayID = displayID
    }

    var isValid: Bool {
        leading.isFinite && top.isFinite &&
            size.width.isFinite && size.width > 0 &&
            size.height.isFinite && size.height > 0
    }

    func frame(in workArea: CGRect, minimum: CGSize) -> CGRect {
        let frame = CGRect(
            x: workArea.minX + leading,
            y: workArea.maxY - top - size.height,
            width: size.width,
            height: size.height
        )
        return Self.fit(frame, in: workArea, minimum: minimum)
    }

    static func fit(_ frame: CGRect, in workArea: CGRect, minimum: CGSize) -> CGRect {
        let size = fittedSize(frame.size, in: workArea, minimum: minimum)
        return CGRect(
            x: min(max(frame.minX, workArea.minX), workArea.maxX - size.width),
            y: min(max(frame.maxY - size.height, workArea.minY), workArea.maxY - size.height),
            width: size.width,
            height: size.height
        )
    }

    static func fittedSize(_ size: CGSize, in workArea: CGRect, minimum: CGSize) -> CGSize {
        CGSize(
            width: min(max(size.width, minimum.width), workArea.width),
            height: min(max(size.height, minimum.height), workArea.height)
        )
    }
}
