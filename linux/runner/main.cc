#include "my_application.h"

int main(int argc, char** argv) {
  // X11 first (XWayland on a Wayland session), any other backend after. A
  // Wayland window can't keep itself above other windows or place itself, so
  // the gear overlay would sink under the trainer app and lose its position;
  // trainer apps under Wine/Proton are X11 windows anyway. GDK_BACKEND=wayland
  // still picks Wayland.
  gdk_set_allowed_backends("x11,*");

  g_autoptr(MyApplication) app = my_application_new();
  return g_application_run(G_APPLICATION(app), argc, argv);
}
