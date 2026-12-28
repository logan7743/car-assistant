// A command-line "node" for a jailbroken iPhone, using the nodejs-mobile engine beside it.
// The engine starts in its slow no-JIT mode unless told otherwise; the entitlements here allow full speed.
#include <dlfcn.h>
#include <libgen.h>
#include <mach-o/dyld.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
int main(int argc, char **argv) {
    char self[1024], real[1024], lib[1200]; unsigned n = sizeof self;
    _NSGetExecutablePath(self, &n); if (!realpath(self, real)) return 1;
    snprintf(lib, sizeof lib, "%s/NodeMobile", dirname(real));
    void *h = dlopen(lib, RTLD_NOW); if (!h) { fprintf(stderr, "%s\n", dlerror()); return 1; }
    int (*start)(int, char **) = dlsym(h, "node_start");
    // node_start wants every argument in one block of memory
    int jit = !getenv("NODE_NO_JIT"), c = argc + jit; size_t size = 32; for (int i = 0; i < argc; i++) size += strlen(argv[i]) + 1;
    char *block = calloc(1, size), **v = calloc(c + 1, sizeof *v), *p = block; int k = 0;
    for (int i = 0; i < argc; i++) {
        v[k++] = p; p = stpcpy(p, argv[i]) + 1;
        if (i == 0 && jit) { v[k++] = p; p = stpcpy(p, "--no-jitless") + 1; }
    }
    return start(c, v);
}
