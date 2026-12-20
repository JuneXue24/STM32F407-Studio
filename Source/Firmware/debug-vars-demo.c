// v0.27.2 C 变量、结构体与指针验收固件：覆盖有符号值、结构体成员偏移、数组、空指针、自引用链表与同名局部变量。
typedef short int16_t;
typedef unsigned short uint16_t;
typedef int int32_t;
typedef unsigned int uint32_t;

typedef struct {
    int16_t temp_c;
    uint16_t flags;
    int32_t delta;
    uint32_t samples[4];
} SensorPacket;

typedef struct ListNode {
    int32_t id;
    struct ListNode *next;
} ListNode;

static int32_t inspect_locals(int32_t seed) __attribute__((noinline));

SensorPacket g_packet;
ListNode g_node_a;
ListNode g_node_b;
ListNode *g_null_ptr;
uint32_t g_addr_table[8];
int32_t g_local_result;

void reset(void) {
    g_packet.temp_c = -25;
    g_packet.flags = 0xA501u;
    g_packet.delta = -123456;
    g_packet.samples[0] = 10u;
    g_packet.samples[1] = 20u;
    g_packet.samples[2] = 30u;
    g_packet.samples[3] = 40u;

    g_node_a.id = 101;
    g_node_a.next = &g_node_b;
    g_node_b.id = 202;
    g_node_b.next = &g_node_a;
    g_null_ptr = (ListNode *)0;

    // 固件自行计算的成员地址对照表，供验收程序核对 DWARF 偏移与类型索引
    g_addr_table[0] = (uint32_t)&g_packet;
    g_addr_table[1] = (uint32_t)&g_packet.temp_c;
    g_addr_table[2] = (uint32_t)&g_packet.flags;
    g_addr_table[3] = (uint32_t)&g_packet.delta;
    g_addr_table[4] = (uint32_t)&g_packet.samples[2];
    g_addr_table[5] = (uint32_t)&g_node_a;
    g_addr_table[6] = (uint32_t)&g_node_b;
    g_addr_table[7] = (uint32_t)&g_node_a.next;

    g_local_result = inspect_locals(-10);

    for (;;) {
        *(volatile uint32_t *)&g_packet.samples[0] = g_packet.samples[0] + 1u;
    }
}

static int32_t inspect_locals(int32_t seed) {
    int32_t shadow_val = seed - 5; // 外层同名局部变量 (-15)
    int32_t sum = shadow_val;
    {
        int32_t shadow_val = 77;   // 内层同名局部变量 (77)
        sum = sum + shadow_val;
    }
    return sum + shadow_val;       // -15 + 77 + (-15) = 47
}
