#include <stdlib.h>
#include "CHeap.h"
#ifdef __GLIBC__
#include <malloc.h>

OzenHeapSnapshot ozen_heap_snapshot(void) {
    struct mallinfo2 info = mallinfo2();
    return (OzenHeapSnapshot){(long)(info.uordblks + info.hblkhd), (long)info.fordblks};
}
#else
OzenHeapSnapshot ozen_heap_snapshot(void) {
    return (OzenHeapSnapshot){-1, -1};
}
#endif
