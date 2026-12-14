#ifndef HEADPHONER_CATALOG_H
#define HEADPHONER_CATALOG_H
#include <stdbool.h>
#include <stddef.h>
// One searchable catalog row. display and settings point into storage.
typedef struct { char *storage; char *display; char *settings; } CatalogEntry;
typedef struct { CatalogEntry *entries; size_t count; } Catalog;
// Loads a generated opra-catalog.txt ("#"-comments skipped). Entries keep file order.
bool catalog_load(const char *path, Catalog *out);
// Case-insensitive substring match on the display name, in file order.
// Returns the number of matches written to indices, up to cap.
size_t catalog_search(const Catalog *c, const char *query, size_t *indices, size_t cap);
void catalog_free(Catalog *c);
#endif
