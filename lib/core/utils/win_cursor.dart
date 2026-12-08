// رصد موضع مؤشر ويندوز عالمياً — يعمل حتى حين تبتلع النوافذ الأصلية
// (مثل متصفح ويبفيو داخل لوحة واتساب) أحداث الفأرة، فلا تصل إشارات
// الخروج إلى طبقة Flutter وتبقى حالات المرور عالقة بلا سبب.

import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';

final class _Point extends Struct {
  @Int32()
  external int x;

  @Int32()
  external int y;
}

final class _Rect extends Struct {
  @Int32()
  external int left;

  @Int32()
  external int top;

  @Int32()
  external int right;

  @Int32()
  external int bottom;
}

final _user32 = DynamicLibrary.open('user32.dll');
final _kernel32 = DynamicLibrary.open('kernel32.dll');

final _getForegroundWindow =
    _user32.lookupFunction<IntPtr Function(), int Function()>(
  'GetForegroundWindow',
);
final _getCursorPos = _user32
    .lookupFunction<Int32 Function(Pointer<_Point>), int Function(
        Pointer<_Point>)>('GetCursorPos');
final _getWindowRect = _user32.lookupFunction<
    Int32 Function(IntPtr, Pointer<_Rect>),
    int Function(int, Pointer<_Rect>)>('GetWindowRect');
final _getWindowThreadProcessId = _user32.lookupFunction<
    Uint32 Function(IntPtr, Pointer<Uint32>),
    int Function(int, Pointer<Uint32>)>('GetWindowThreadProcessId');
final _getCurrentProcessId =
    _kernel32.lookupFunction<Uint32 Function(), int Function()>(
  'GetCurrentProcessId',
);

/// هل المؤشر داخل نافذة تطبيقنا المرئية الآن؟
///
/// على غير ويندوز تُرجع true (لا رصد) حتى لا تتوقف ميزات المرور.
bool pointerInsideAppWindow() {
  if (!Platform.isWindows) return true;
  final hwnd = _getForegroundWindow();
  if (hwnd == 0) return false;
  // نافذة تطبيق آخر في المقدمة = المستخدم خارج تطبيقنا فعلياً.
  final pid = calloc<Uint32>();
  try {
    _getWindowThreadProcessId(hwnd, pid);
    if (pid.value != _getCurrentProcessId()) return false;
  } finally {
    calloc.free(pid);
  }
  final rect = calloc<_Rect>();
  final pt = calloc<_Point>();
  try {
    if (_getWindowRect(hwnd, rect) == 0) return false;
    if (_getCursorPos(pt) == 0) return false;
    return pt.ref.x >= rect.ref.left &&
        pt.ref.x <= rect.ref.right &&
        pt.ref.y >= rect.ref.top &&
        pt.ref.y <= rect.ref.bottom;
  } finally {
    calloc.free(rect);
    calloc.free(pt);
  }
}
