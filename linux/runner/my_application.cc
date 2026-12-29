#include "my_application.h"

#include <cstring>

#include <flutter_linux/flutter_linux.h>
#include <gdk-pixbuf/gdk-pixbuf.h>
#ifdef GDK_WINDOWING_X11
#include <gdk/gdkx.h>
#endif

#include "flutter/generated_plugin_registrant.h"

struct _MyApplication {
  GtkApplication parent_instance;
  char** dart_entrypoint_arguments;
  GtkWindow* main_window;
  FlMethodChannel* native_share_channel;
  FlMethodChannel* app_icon_channel;
};

G_DEFINE_TYPE(MyApplication, my_application, GTK_TYPE_APPLICATION)

// Handles `com.fuckuestc.app/native_share` MethodChannel calls on Linux using
// native GTK3/GDK-Pixbuf (works seamlessly on both X11 and Wayland).
static void native_share_method_call_cb(FlMethodChannel* /*channel*/,
                                        FlMethodCall* method_call,
                                        gpointer user_data) {
  MyApplication* self = MY_APPLICATION(user_data);
  const gchar* method = fl_method_call_get_name(method_call);
  FlValue* args = fl_method_call_get_args(method_call);
  g_autoptr(FlMethodResponse) response = nullptr;

  if (std::strcmp(method, "copyImageToClipboard") == 0) {
    const gchar* path = nullptr;
    if (args != nullptr && fl_value_get_type(args) == FL_VALUE_TYPE_MAP) {
      FlValue* path_val = fl_value_lookup_string(args, "path");
      if (path_val != nullptr &&
          fl_value_get_type(path_val) == FL_VALUE_TYPE_STRING) {
        path = fl_value_get_string(path_val);
      }
    }
    if (path == nullptr || path[0] == '\0') {
      response = FL_METHOD_RESPONSE(fl_method_error_response_new(
          "INVALID_PATH", "Image path is required", nullptr));
    } else {
      g_autoptr(GError) error = nullptr;
      g_autoptr(GdkPixbuf) pixbuf = gdk_pixbuf_new_from_file(path, &error);
      if (pixbuf == nullptr) {
        response = FL_METHOD_RESPONSE(fl_method_error_response_new(
            "PIXBUF_DECODE_FAILED",
            error != nullptr ? error->message : "Failed to load image file",
            nullptr));
      } else {
        GtkClipboard* clipboard = gtk_clipboard_get(GDK_SELECTION_CLIPBOARD);
        gtk_clipboard_set_image(clipboard, pixbuf);
        gtk_clipboard_store(clipboard);
        g_autoptr(FlValue) ok = fl_value_new_bool(TRUE);
        response = FL_METHOD_RESPONSE(fl_method_success_response_new(ok));
      }
    }
  } else if (std::strcmp(method, "pickImageFile") == 0) {
    GtkWidget* dialog = gtk_file_chooser_dialog_new(
        "选择图片", self->main_window, GTK_FILE_CHOOSER_ACTION_OPEN,
        "取消", GTK_RESPONSE_CANCEL,
        "打开", GTK_RESPONSE_ACCEPT,
        nullptr);
    GtkFileFilter* filter = gtk_file_filter_new();
    gtk_file_filter_set_name(filter, "图片文件");
    gtk_file_filter_add_pixbuf_formats(filter);
    gtk_file_chooser_add_filter(GTK_FILE_CHOOSER(dialog), filter);

    gint res = gtk_dialog_run(GTK_DIALOG(dialog));
    if (res == GTK_RESPONSE_ACCEPT) {
      g_autofree gchar* filename =
          gtk_file_chooser_get_filename(GTK_FILE_CHOOSER(dialog));
      if (filename != nullptr) {
        g_autoptr(FlValue) val = fl_value_new_string(filename);
        response = FL_METHOD_RESPONSE(fl_method_success_response_new(val));
      } else {
        response = FL_METHOD_RESPONSE(fl_method_success_response_new(nullptr));
      }
    } else {
      response = FL_METHOD_RESPONSE(fl_method_success_response_new(nullptr));
    }
    gtk_widget_destroy(dialog);
  } else {
    response = FL_METHOD_RESPONSE(fl_method_not_implemented_response_new());
  }

  g_autoptr(GError) respond_error = nullptr;
  if (!fl_method_call_respond(method_call, response, &respond_error)) {
    g_warning("Failed to respond to native_share call '%s': %s", method,
              respond_error != nullptr ? respond_error->message : "unknown");
  }
}

// Handles `com.fuckuestc.app/app_icon` calls on Linux: updates the live GTK
// window / taskbar icon immediately AND writes user-level XDG hicolor icon
// overrides (`$XDG_DATA_HOME/icons/hicolor/*/apps/fuckuestc-app.png`) so the
// desktop application launcher reflects the chosen icon too.
static void app_icon_method_call_cb(FlMethodChannel* /*channel*/,
                                    FlMethodCall* method_call,
                                    gpointer user_data) {
  MyApplication* self = MY_APPLICATION(user_data);
  const gchar* method = fl_method_call_get_name(method_call);
  FlValue* args = fl_method_call_get_args(method_call);
  g_autoptr(FlMethodResponse) response = nullptr;

  if (std::strcmp(method, "setWindowIcon") == 0) {
    FlValue* bytes_val = nullptr;
    if (args != nullptr && fl_value_get_type(args) == FL_VALUE_TYPE_MAP) {
      bytes_val = fl_value_lookup_string(args, "bytes");
    }
    if (bytes_val == nullptr ||
        fl_value_get_type(bytes_val) != FL_VALUE_TYPE_UINT8_LIST) {
      response = FL_METHOD_RESPONSE(fl_method_error_response_new(
          "INVALID_BYTES", "Icon PNG bytes are required", nullptr));
    } else {
      const uint8_t* data = fl_value_get_uint8_list(bytes_val);
      size_t len = fl_value_get_length(bytes_val);
      g_autoptr(GError) error = nullptr;
      g_autoptr(GdkPixbufLoader) loader = gdk_pixbuf_loader_new();
      if (!gdk_pixbuf_loader_write(loader, data, len, &error) ||
          !gdk_pixbuf_loader_close(loader, &error)) {
        response = FL_METHOD_RESPONSE(fl_method_error_response_new(
            "PIXBUF_DECODE_FAILED",
            error != nullptr ? error->message : "Failed to decode icon PNG",
            nullptr));
      } else {
        GdkPixbuf* pixbuf = gdk_pixbuf_loader_get_pixbuf(loader);
        if (pixbuf == nullptr) {
          response = FL_METHOD_RESPONSE(fl_method_error_response_new(
              "PIXBUF_NULL", "Decoded icon pixbuf was null", nullptr));
        } else {
          if (self->main_window != nullptr) {
            gtk_window_set_icon(self->main_window, pixbuf);
          }
          gtk_window_set_default_icon(pixbuf);

          // Best-effort XDG user hicolor icon override (takes priority over
          // /usr/share/icons/hicolor per freedesktop Icon Theme spec).
          const gchar* data_dir = g_get_user_data_dir();
          if (data_dir != nullptr && data_dir[0] != '\0') {
            static const int kSizes[] = {48, 96, 192};
            for (int sz : kSizes) {
              g_autofree gchar* dir_path = g_strdup_printf(
                  "%s/icons/hicolor/%dx%d/apps", data_dir, sz, sz);
              if (g_mkdir_with_parents(dir_path, 0755) == 0) {
                g_autofree gchar* file_path =
                    g_build_filename(dir_path, "fuckuestc-app.png", nullptr);
                g_autoptr(GdkPixbuf) scaled = gdk_pixbuf_scale_simple(
                    pixbuf, sz, sz, GDK_INTERP_BILINEAR);
                if (scaled != nullptr) {
                  gdk_pixbuf_save(scaled, file_path, "png", nullptr, nullptr);
                }
              }
            }
            g_autofree gchar* hicolor_root =
                g_build_filename(data_dir, "icons", "hicolor", nullptr);
            g_autofree gchar* quoted = g_shell_quote(hicolor_root);
            g_autofree gchar* cmd =
                g_strdup_printf("gtk-update-icon-cache -f -t %s", quoted);
            g_spawn_command_line_async(cmd, nullptr);
          }

          g_autoptr(FlValue) ok = fl_value_new_bool(TRUE);
          response = FL_METHOD_RESPONSE(fl_method_success_response_new(ok));
        }
      }
    }
  } else {
    response = FL_METHOD_RESPONSE(fl_method_not_implemented_response_new());
  }

  g_autoptr(GError) respond_error = nullptr;
  if (!fl_method_call_respond(method_call, response, &respond_error)) {
    g_warning("Failed to respond to app_icon call '%s': %s", method,
              respond_error != nullptr ? respond_error->message : "unknown");
  }
}

// Implements GApplication::activate.
static void my_application_activate(GApplication* application) {
  MyApplication* self = MY_APPLICATION(application);
  GtkWindow* window =
      GTK_WINDOW(gtk_application_window_new(GTK_APPLICATION(application)));
  self->main_window = window;

  // Use a header bar when running in GNOME as this is the common style used
  // by applications and is the setup most users will be using (e.g. Ubuntu
  // desktop).
  // If running on X and not using GNOME then just use a traditional title bar
  // in case the window manager does more exotic layout, e.g. tiling.
  // If running on Wayland assume the header bar will work (may need changing
  // if future cases occur).
  gboolean use_header_bar = TRUE;
#ifdef GDK_WINDOWING_X11
  GdkScreen* screen = gtk_window_get_screen(window);
  if (GDK_IS_X11_SCREEN(screen)) {
    const gchar* wm_name = gdk_x11_screen_get_window_manager_name(screen);
    if (g_strcmp0(wm_name, "GNOME Shell") != 0) {
      use_header_bar = FALSE;
    }
  }
#endif
  if (use_header_bar) {
    GtkHeaderBar* header_bar = GTK_HEADER_BAR(gtk_header_bar_new());
    gtk_widget_show(GTK_WIDGET(header_bar));
    gtk_header_bar_set_title(header_bar, "清水河畔");
    gtk_header_bar_set_show_close_button(header_bar, TRUE);
    gtk_window_set_titlebar(window, GTK_WIDGET(header_bar));
  } else {
    gtk_window_set_title(window, "清水河畔");
  }

  gtk_window_set_default_size(window, 1280, 720);
  gtk_widget_show(GTK_WIDGET(window));

  g_autoptr(FlDartProject) project = fl_dart_project_new();
  fl_dart_project_set_dart_entrypoint_arguments(project, self->dart_entrypoint_arguments);

  FlView* view = fl_view_new(project);
  gtk_widget_show(GTK_WIDGET(view));
  gtk_container_add(GTK_CONTAINER(window), GTK_WIDGET(view));

  fl_register_plugins(FL_PLUGIN_REGISTRY(view));

  g_autoptr(FlPluginRegistrar) share_registrar =
      fl_plugin_registry_get_registrar_for_plugin(
          FL_PLUGIN_REGISTRY(view), "FuckUestcNativeShare");
  if (share_registrar != nullptr) {
    FlBinaryMessenger* messenger =
        fl_plugin_registrar_get_messenger(share_registrar);
    g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
    g_clear_object(&self->native_share_channel);
    self->native_share_channel = fl_method_channel_new(
        messenger, "com.fuckuestc.app/native_share", FL_METHOD_CODEC(codec));
    fl_method_channel_set_method_call_handler(
        self->native_share_channel, native_share_method_call_cb, self, nullptr);

    g_clear_object(&self->app_icon_channel);
    self->app_icon_channel = fl_method_channel_new(
        messenger, "com.fuckuestc.app/app_icon", FL_METHOD_CODEC(codec));
    fl_method_channel_set_method_call_handler(
        self->app_icon_channel, app_icon_method_call_cb, self, nullptr);
  }

  gtk_widget_grab_focus(GTK_WIDGET(view));
}

// Implements GApplication::local_command_line.
static gboolean my_application_local_command_line(GApplication* application, gchar*** arguments, int* exit_status) {
  MyApplication* self = MY_APPLICATION(application);
  // Strip out the first argument as it is the binary name.
  self->dart_entrypoint_arguments = g_strdupv(*arguments + 1);

  g_autoptr(GError) error = nullptr;
  if (!g_application_register(application, nullptr, &error)) {
     g_warning("Failed to register: %s", error->message);
     *exit_status = 1;
     return TRUE;
  }

  g_application_activate(application);
  *exit_status = 0;

  return TRUE;
}

// Implements GApplication::startup.
static void my_application_startup(GApplication* application) {
  //MyApplication* self = MY_APPLICATION(object);

  // Perform any actions required at application startup.

  G_APPLICATION_CLASS(my_application_parent_class)->startup(application);
}

// Implements GApplication::shutdown.
static void my_application_shutdown(GApplication* application) {
  //MyApplication* self = MY_APPLICATION(object);

  // Perform any actions required at application shutdown.

  G_APPLICATION_CLASS(my_application_parent_class)->shutdown(application);
}

// Implements GObject::dispose.
static void my_application_dispose(GObject* object) {
  MyApplication* self = MY_APPLICATION(object);
  if (self->native_share_channel != nullptr) {
    fl_method_channel_set_method_call_handler(self->native_share_channel,
                                              nullptr, nullptr, nullptr);
  }
  if (self->app_icon_channel != nullptr) {
    fl_method_channel_set_method_call_handler(self->app_icon_channel,
                                              nullptr, nullptr, nullptr);
  }
  g_clear_object(&self->native_share_channel);
  g_clear_object(&self->app_icon_channel);
  self->main_window = nullptr;
  g_clear_pointer(&self->dart_entrypoint_arguments, g_strfreev);
  G_OBJECT_CLASS(my_application_parent_class)->dispose(object);
}

static void my_application_class_init(MyApplicationClass* klass) {
  G_APPLICATION_CLASS(klass)->activate = my_application_activate;
  G_APPLICATION_CLASS(klass)->local_command_line = my_application_local_command_line;
  G_APPLICATION_CLASS(klass)->startup = my_application_startup;
  G_APPLICATION_CLASS(klass)->shutdown = my_application_shutdown;
  G_OBJECT_CLASS(klass)->dispose = my_application_dispose;
}

static void my_application_init(MyApplication* self) {}

MyApplication* my_application_new() {
  // Set the program name to the application ID, which helps various systems
  // like GTK and desktop environments map this running application to its
  // corresponding .desktop file. This ensures better integration by allowing
  // the application to be recognized beyond its binary name.
  g_set_prgname(APPLICATION_ID);

  return MY_APPLICATION(g_object_new(my_application_get_type(),
                                     "application-id", APPLICATION_ID,
                                     "flags", G_APPLICATION_NON_UNIQUE,
                                     nullptr));
}
