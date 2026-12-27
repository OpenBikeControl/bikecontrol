#ifndef RUNNER_MULTI_WINDOW_H_
#define RUNNER_MULTI_WINDOW_H_

#include <flutter_linux/flutter_linux.h>
#include <gtk/gtk.h>

// multi_window_native on Linux: the package ships no Linux plugin, so the
// runner answers its method channel itself, as the Windows runner does. The
// main engine can open secondary windows (the gear overlay), each with its own
// engine, and any window's notifyAllWindows call reaches every engine.
//
// Call once for the main window, after its plugins are registered.
void multi_window_attach_main(FlView* view, GtkWindow* window);

#endif  // RUNNER_MULTI_WINDOW_H_
