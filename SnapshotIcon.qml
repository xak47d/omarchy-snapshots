import QtQuick
import QtQuick.Shapes
import qs.Commons

// A rewind arrow around a solid block: going back to a saved copy. The block is
// filled and the ring is a single heavy stroke because the bar draws this at
// around 12px, where faint or thin detail disappears. Drawn on a 24-unit grid
// and scaled by the path itself, so it stays sharp at any size.
Item {
  id: root

  property real iconSize: Style.font.icon
  property color color: Color.foreground

  readonly property real unit: iconSize / 24

  width: iconSize
  height: iconSize
  implicitWidth: iconSize
  implicitHeight: iconSize

  Shape {
    width: 24
    height: 24
    scale: root.unit
    transformOrigin: Item.TopLeft
    // Antialiases in the shader, so it needs no multisampled layer.
    preferredRendererType: Shape.CurveRenderer

    // Ring, open at the upper left where the arrowhead sits.
    ShapePath {
      strokeColor: root.color
      strokeWidth: 2.3
      fillColor: "transparent"
      capStyle: ShapePath.RoundCap
      joinStyle: ShapePath.RoundJoin
      PathSvg { path: "M 2.6 12 A 9.4 9.4 0 1 0 12 2.6 A 9.8 9.8 0 0 0 5 5.4 L 2.6 7.8" }
    }

    ShapePath {
      strokeColor: root.color
      strokeWidth: 2.3
      fillColor: "transparent"
      capStyle: ShapePath.RoundCap
      joinStyle: ShapePath.RoundJoin
      PathSvg { path: "M 2.6 2.6 V 7.8 H 7.6" }
    }

    // The saved copy.
    ShapePath {
      strokeWidth: -1
      fillColor: root.color
      PathSvg { path: "M 11 9.2 H 14 A 1.8 1.8 0 0 1 15.8 11 V 14 A 1.8 1.8 0 0 1 14 15.8 H 11 A 1.8 1.8 0 0 1 9.2 14 V 11 A 1.8 1.8 0 0 1 11 9.2 Z" }
    }
  }
}
