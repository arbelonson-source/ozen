#include <stdlib.h>
#include "CHeap.h"
#ifdef __GLIBC__
#include <malloc.h>
long ozen_heap_bytes(void) {
    struct mallinfo2 info = mallinfo2();
    return (long)(info.uordblks + info.hblkhd);
}
#else
long ozen_heap_bytes(void) { return -1; }
#endif
