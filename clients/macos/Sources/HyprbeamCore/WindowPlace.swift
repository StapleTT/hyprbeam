import CoreGraphics

/// Where a window was, for the next time.
public enum WindowPlace {
  /// The screen for a saved frame and the frame to use there, or nil when no screen shows enough of it any more.
  ///
  /// - Parameter screens: The part of each screen that windows may use.
  public static func fit(_ frame: CGRect, into screens: [CGRect], smallest: CGSize) -> (screen: Int, frame: CGRect)? {
    guard frame.width >= smallest.width, frame.height >= smallest.height else { return nil }
    func seen(_ screen: CGRect) -> Double {
      let part = screen.intersection(frame)
      return part.isNull ? 0 : part.width * part.height
    }
    guard let best = screens.indices.max(by: { seen(screens[$0]) < seen(screens[$1]) }), seen(screens[best]) > frame.width * frame.height / 4 else { return nil }
    let screen = screens[best]
    var place = frame
    place.size = CGSize(width: min(frame.width, screen.width), height: min(frame.height, screen.height))
    place.origin.x = min(max(frame.minX, screen.minX), screen.maxX - place.width)
    place.origin.y = min(max(frame.minY, screen.minY), screen.maxY - place.height)
    return (best, place)
  }
}
