#include "my_application.h"

int main(int argc, char** argv) {
  // Let GTK3 choose the native display backend (Wayland on Wayland sessions
  // for crisp native 2x HiDPI and tear-free presentation, X11 on Xorg).
  g_autoptr(MyApplication) app = my_application_new();
  return g_application_run(G_APPLICATION(app), argc, argv);
}
