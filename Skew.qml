import QtQuick

// A rectangle that leans like the slices. Its bottom left corner stays at x.
Rectangle {
  property real lean: 0.2204
  antialiasing: true
  transform: Matrix4x4 {
    matrix: Qt.matrix4x4(1, -lean, 0, lean * height, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1)
  }
}
