#include <cstdlib>

#include "my_application.h"

int main(int argc, char** argv) {
  // Work around Flutter 3.50.x Linux Wayland FlViewRendererSubsurface
  // GTK/raster deadlock on GNOME/Mutter and wlroots compositors by preferring
  // XWayland first with automatic Wayland fallback via GTK3's process-local
  // `gdk_set_allowed_backends("x11,wayland")` (avoids leaking `GDK_BACKEND`
  // into child browsers launched by `xdg-open` and avoids startup failure if
  // `DISPLAY` is stale).
  // Users can still opt into native Wayland explicitly via GDK_BACKEND=wayland
  // or FUCKUESTC_USE_WAYLAND=1.
  const char* gdk_backend = std::getenv("GDK_BACKEND");
  const char* force_wayland = std::getenv("FUCKUESTC_USE_WAYLAND");
  const char* wayland_display = std::getenv("WAYLAND_DISPLAY");
  const char* x11_display = std::getenv("DISPLAY");
  if ((gdk_backend == nullptr || gdk_backend[0] == '\0') &&
      (force_wayland == nullptr || force_wayland[0] == '\0') &&
      wayland_display != nullptr && wayland_display[0] != '\0' &&
      x11_display != nullptr && x11_display[0] != '\0') {
    if (gdk_backend != nullptr && gdk_backend[0] == '\0') {
      unsetenv("GDK_BACKEND");
    }
    gdk_set_allowed_backends("x11,wayland");
  }

  g_autoptr(MyApplication) app = my_application_new();
  return g_application_run(G_APPLICATION(app), argc, argv);
}
