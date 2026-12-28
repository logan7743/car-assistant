// Reads or writes the home screen layout over USB, using the same service Finder uses. Runs on the Mac.
// Build: clang tools/icons.c -I/opt/homebrew/include -L/opt/homebrew/lib -limobiledevice-1.0 -lplist-2.0 -o build/icons
// icons get > layout.plist | icons set layout.plist
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <libimobiledevice/libimobiledevice.h>
#include <libimobiledevice/sbservices.h>
#include <plist/plist.h>
int main(int n, char **v) {
    idevice_t phone; sbservices_client_t home; plist_t state = NULL; char *xml = NULL; uint32_t size = 0;
    char **found = NULL; int phones = 0; idevice_get_device_list(&found, &phones);
    if (phones > 1) return fprintf(stderr, "more than one phone is plugged in, unplug the others\n"), 1;
    if (n < 2 || idevice_new(&phone, NULL) || sbservices_client_start_service(phone, &home, "icons")) return fprintf(stderr, "no phone found\n"), 1;
    if (!strcmp(v[1], "get")) {
        if (sbservices_get_icon_state(home, &state, "2") || !state) return fprintf(stderr, "could not read the layout\n"), 1;
        plist_to_xml(state, &xml, &size); fwrite(xml, 1, size, stdout);
    } else if (n > 2) {
        FILE *f = fopen(v[2], "rb"); if (!f) return perror(v[2]), 1;
        xml = malloc(1 << 20); size = fread(xml, 1, 1 << 20, f); plist_from_memory(xml, size, &state, NULL);
        int e = state ? sbservices_set_icon_state(home, state) : -1; fprintf(stderr, "set: %d\n", e); if (e) return 1;
    }
    sbservices_client_free(home); idevice_free(phone); return 0;
}
