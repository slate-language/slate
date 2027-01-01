/* A script that imports a module, and a program that hands it over: slate never looks for a file, and
 * what there is to import is whatever `library` says there is. */

#include "slate.h"
#include <stdio.h>
#include <string.h>

/* Called for each `.sl` import. What it gives is copied, so it may come from anywhere. */
static void library(slate_vm *vm, const uint8_t *from, size_t from_len,
                    const uint8_t *wanted, size_t len, uint8_t *user) {
    (void)user;

    if (len == 10 && memcmp(wanted, "./tools.sl", 10) == 0) {
        const char *text = "export double(n) = n * 2";

        slate_give_source(vm, (uint8_t *)"tools.sl", 8, (uint8_t *)text, strlen(text));
    } else {
        const char *why = "this program has only ./tools.sl to import";

        printf("%.*s asks for %.*s\n", (int)from_len, (const char *)from, (int)len, (const char *)wanted);
        slate_refuse_source(vm, (uint8_t *)why, strlen(why));
    }
}

static void heard(const uint8_t *line, size_t len, uint8_t *user) {
    (void)user;
    printf("%.*s\n", (int)len, (const char *)line);
}

static void run(slate_vm *vm, const char *text) {
    if (slate_eval(vm, (uint8_t *)text, strlen(text), (uint8_t *)"main.sl", 7) != 0)
        printf("%s", (const char *)slate_error(vm));
}

int main(void) {
    slate_vm *vm = slate_new_restricted(0);

    if (vm == NULL) return 1;

    slate_on_output(vm, heard, NULL);

    if (slate_sources(vm, library, NULL) != 0) {
        fprintf(stderr, "%s\n", (const char *)slate_error(vm));
        slate_free(vm);
        return 1;
    }

    run(vm, "import { double } from \"./tools.sl\"\nprint(double(21))");
    run(vm, "import { more } from \"./none.sl\"");
    slate_free(vm);
    return 0;
}
