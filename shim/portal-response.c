// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Preloaded into PrusaSlicer, for two ways Selkies 2.3.1 answers portal file
// dialogs (org.freedesktop.portal.Request's Response) unlike xdg-desktop-portal,
// which GTK 3 relies on:
//
// - GTK subscribes with G_DBUS_SIGNAL_FLAGS_NO_MATCH_RULE, expecting Response
//   sent to it alone. Selkies broadcasts it, and the bus hands a broadcast only
//   to connections whose match rules ask for it, so GTK never hears the answer
//   and the dialog never returns. Without the flag, GDBus adds the rule.
// - GTK reads the "uris" result of every Response, a cancelled one included.
//   Selkies leaves it out unless files were picked, and GTK crashes on the
//   missing list. An empty one is added.
//
// ponytail: drop this once Selkies answers as xdg-desktop-portal does.

#define _GNU_SOURCE
#include <dlfcn.h>
#include <string.h>
#include <gio/gio.h>

typedef guint (*subscribe_fn)(GDBusConnection *, const gchar *, const gchar *,
                              const gchar *, const gchar *, const gchar *,
                              GDBusSignalFlags, GDBusSignalCallback, gpointer,
                              GDestroyNotify);

struct subscriber {
    GDBusSignalCallback callback;
    gpointer user_data;
    GDestroyNotify user_data_free_func;
};

// The Response parameters with an empty "uris" where they have none; NULL when
// they need nothing.
static GVariant *with_uris(GVariant *parameters)
{
    if (!g_variant_is_of_type(parameters, G_VARIANT_TYPE("(ua{sv})")))
        return NULL;
    guint32 response;
    GVariant *results;
    g_variant_get(parameters, "(u@a{sv})", &response, &results);
    GVariant *uris = g_variant_lookup_value(results, "uris", NULL);
    if (uris) {
        g_variant_unref(uris);
        g_variant_unref(results);
        return NULL;
    }
    GVariantBuilder builder;
    g_variant_builder_init(&builder, G_VARIANT_TYPE_VARDICT);
    GVariantIter iter;
    const gchar *key;
    GVariant *value;
    g_variant_iter_init(&iter, results);
    while (g_variant_iter_next(&iter, "{&sv}", &key, &value)) {
        g_variant_builder_add(&builder, "{sv}", key, value);
        g_variant_unref(value);
    }
    g_variant_builder_add(&builder, "{sv}", "uris", g_variant_new_strv(NULL, 0));
    g_variant_unref(results);
    return g_variant_ref_sink(
        g_variant_new("(u@a{sv})", response, g_variant_builder_end(&builder)));
}

static void on_signal(GDBusConnection *connection, const gchar *sender,
                      const gchar *object_path, const gchar *interface_name,
                      const gchar *signal_name, GVariant *parameters,
                      gpointer user_data)
{
    struct subscriber *s = user_data;
    GVariant *fixed = g_strcmp0(signal_name, "Response") == 0 ? with_uris(parameters) : NULL;
    s->callback(connection, sender, object_path, interface_name, signal_name,
                fixed ? fixed : parameters, s->user_data);
    if (fixed)
        g_variant_unref(fixed);
}

static void free_subscriber(gpointer data)
{
    struct subscriber *s = data;
    if (s->user_data_free_func)
        s->user_data_free_func(s->user_data);
    g_free(s);
}

guint g_dbus_connection_signal_subscribe(GDBusConnection *connection,
                                         const gchar *sender,
                                         const gchar *interface_name,
                                         const gchar *member,
                                         const gchar *object_path,
                                         const gchar *arg0,
                                         GDBusSignalFlags flags,
                                         GDBusSignalCallback callback,
                                         gpointer user_data,
                                         GDestroyNotify user_data_free_func)
{
    static subscribe_fn real;
    if (!real)
        real = (subscribe_fn)dlsym(RTLD_NEXT, "g_dbus_connection_signal_subscribe");
    if (g_strcmp0(interface_name, "org.freedesktop.portal.Request") != 0)
        return real(connection, sender, interface_name, member, object_path, arg0,
                    flags, callback, user_data, user_data_free_func);
    struct subscriber *s = g_new(struct subscriber, 1);
    *s = (struct subscriber){callback, user_data, user_data_free_func};
    return real(connection, sender, interface_name, member, object_path, arg0,
                flags & ~G_DBUS_SIGNAL_FLAGS_NO_MATCH_RULE, on_signal, s,
                free_subscriber);
}
