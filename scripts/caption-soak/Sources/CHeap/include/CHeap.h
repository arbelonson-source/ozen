typedef struct {
    long live_bytes;
    long free_arena_bytes;
} OzenHeapSnapshot;

OzenHeapSnapshot ozen_heap_snapshot(void);
