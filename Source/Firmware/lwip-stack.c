/*
 * STM32F407VET6 Isolated LwIP Protocol Stack Verification Firmware (v0.35.1)
 *
 * Architecture:
 *   - Static IPv4 netif: 192.168.1.101 / 255.255.255.0 / gw 192.168.1.1
 *     MAC: 02:00:40:7E:01:01 -> XYDSTM32EthMAC (0x40028000) -> XYDVirtualSwitch
 *   - Virtual-time SysTick (72 MHz / 72000 = 1 ms tick) -> sys_now_ms & timers
 *   - pbuf pool (8 x 256 B) with strict alloc/free accounting (zero leak)
 *   - FreeRTOS-style tcpip_thread + lock-free sys_mbox (fed by ETH_IRQHandler & SysTick)
 *   - Protocol layers: ARP -> IPv4 -> ICMP Echo -> UDP Echo -> TCP (3-way handshake,
 *     data echo, RTO retransmission on packet loss, link-down timeout/abort, FIN close)
 *
 * SRAM Telemetry (0x20000000, 32 x uint32_t):
 *   [0]  magic (0x4C574950 "LWIP")  [1]  stage               [2]  cmd_mailbox
 *   [3]  done_seq                   [4]  sys_tick_ms         [5]  netif_link_up
 *   [6]  link_callback_count        [7]  netif_tx_count      [8]  netif_rx_count
 *   [9]  pbuf_alloc_count           [10] pbuf_free_count     [11] pbuf_in_use
 *   [12] tcpip_thread_loops         [13] mbox_post_count     [14] mbox_fetch_count
 *   [15] timer_tick_count           [16] arp_tx_count        [17] arp_rx_count
 *   [18] arp_resolved_ip            [19] icmp_tx_count       [20] icmp_rx_count
 *   [21] icmp_last_seq              [22] udp_tx_count        [23] udp_rx_count
 *   [24] udp_echo_matched           [25] tcp_state           [26] tcp_tx_count
 *   [27] tcp_rx_count               [28] tcp_retransmit_cnt  [29] tcp_timeout_cnt
 *   [30] tcp_echo_matched           [31] tcp_closed_clean
 */

#include <stdint.h>

#define TELEM       ((volatile uint32_t *)0x20000000UL)
#define TX_RING_PTR ((volatile uint32_t *)0x20000400UL)
#define RX_RING_PTR ((volatile uint32_t *)0x20000440UL)
#define TX_BUFS_ADR 0x20000800UL
#define RX_BUFS_ADR 0x20000A00UL

#define ETH_MACCR    (*(volatile uint32_t *)0x40028000UL)
#define ETH_MACMIIAR (*(volatile uint32_t *)0x40028010UL)
#define ETH_MACMIIDR (*(volatile uint32_t *)0x40028014UL)
#define ETH_DMABMR   (*(volatile uint32_t *)0x40029000UL)
#define ETH_DMATPDR  (*(volatile uint32_t *)0x40029004UL)
#define ETH_DMARPDR  (*(volatile uint32_t *)0x40029008UL)
#define ETH_DMARDLAR (*(volatile uint32_t *)0x4002900CUL)
#define ETH_DMATDLAR (*(volatile uint32_t *)0x40029010UL)
#define ETH_DMASR    (*(volatile uint32_t *)0x40029014UL)
#define ETH_DMAOMR   (*(volatile uint32_t *)0x40029018UL)
#define ETH_DMAIER   (*(volatile uint32_t *)0x4002901CUL)

#define NVIC_ISER1   (*(volatile uint32_t *)0xE000E104UL)
#define SYST_CSR     (*(volatile uint32_t *)0xE000E010UL)
#define SYST_RVR     (*(volatile uint32_t *)0xE000E014UL)
#define SYST_CVR     (*(volatile uint32_t *)0xE000E018UL)

#define PBUF_POOL_SIZE 8
#define PBUF_CAPACITY  256
#define MBOX_CAPACITY  32

#define MSG_RX_READY   1U
#define MSG_TIMER_TICK 2U

#define TCP_CLOSED      0U
#define TCP_SYN_SENT    1U
#define TCP_ESTABLISHED 2U
#define TCP_FIN_WAIT    3U
#define TCP_TIMED_OUT   4U
#define TCP_ABORTED     5U

typedef struct {
    uint8_t in_use;
    uint16_t len;
    uint8_t data[PBUF_CAPACITY];
} pbuf_t;

typedef struct {
    uint32_t msg_type;
    uint32_t arg;
} tcpip_msg_t;

typedef struct {
    uint8_t mac[6];
    uint8_t ip[4];
    uint8_t mask[4];
    uint8_t gw[4];
    uint8_t link_up;
} netif_t;

typedef struct {
    uint8_t valid;
    uint8_t ip[4];
    uint8_t mac[6];
} arp_entry_t;

typedef struct {
    uint32_t state;
    uint16_t local_port;
    uint16_t remote_port;
    uint8_t remote_ip[4];
    uint32_t snd_nxt;
    uint32_t rcv_nxt;
    uint32_t last_tx_ms;
    uint32_t rto_ms;
    uint32_t retries;
    uint32_t max_retries;
    uint8_t expect_echo;
    uint8_t echo_received;
    uint8_t send_payload[16];
    uint16_t send_len;
} tcp_pcb_t;

static pbuf_t pbuf_pool[PBUF_POOL_SIZE];
static volatile tcpip_msg_t sys_mbox[MBOX_CAPACITY];
static volatile uint32_t mbox_head;
static volatile uint32_t mbox_tail;
static volatile uint32_t sys_now_ms;
static volatile uint32_t last_tick_post_ms;
static volatile uint32_t tx_ring_idx;
static volatile uint32_t rx_ring_idx;
static uint32_t last_link_poll_ms;
static uint32_t active_cmd;
static uint8_t expected_udp[16];
static uint16_t expected_udp_len;
static uint8_t udp_wait_reply;
static uint8_t icmp_wait_reply;
static uint16_t icmp_wait_seq;
static uint8_t arp_wait_reply;
static uint16_t ip_id_counter;

static netif_t g_netif;
static arp_entry_t g_arp;
static tcp_pcb_t g_tcp;

void *memcpy(void *dst, const void *src, uint32_t n) {
    uint8_t *d = (uint8_t *)dst;
    const uint8_t *s = (const uint8_t *)src;
    for (uint32_t i = 0; i < n; i++) d[i] = s[i];
    return dst;
}

void *memset(void *dst, int val, uint32_t n) {
    uint8_t *d = (uint8_t *)dst;
    for (uint32_t i = 0; i < n; i++) d[i] = (uint8_t)val;
    return dst;
}

static int bytes_eq(const uint8_t *a, const uint8_t *b, uint32_t n) {
    for (uint32_t i = 0; i < n; i++) {
        if (a[i] != b[i]) return 0;
    }
    return 1;
}

static uint16_t read_be16(const uint8_t *p) {
    return (uint16_t)(((uint16_t)p[0] << 8) | p[1]);
}

static void write_be16(uint8_t *p, uint16_t v) {
    p[0] = (uint8_t)(v >> 8);
    p[1] = (uint8_t)(v & 0xFFU);
}

static uint32_t read_be32(const uint8_t *p) {
    return ((uint32_t)p[0] << 24) | ((uint32_t)p[1] << 16) | ((uint32_t)p[2] << 8) | p[3];
}

static void write_be32(uint8_t *p, uint32_t v) {
    p[0] = (uint8_t)(v >> 24);
    p[1] = (uint8_t)((v >> 16) & 0xFFU);
    p[2] = (uint8_t)((v >> 8) & 0xFFU);
    p[3] = (uint8_t)(v & 0xFFU);
}

static uint16_t checksum16(const uint8_t *buf, uint32_t len) {
    uint32_t sum = 0;
    uint32_t i = 0;
    while (i + 1U < len) {
        sum += ((uint32_t)buf[i] << 8) | buf[i + 1U];
        i += 2U;
    }
    if (i < len) sum += ((uint32_t)buf[i] << 8);
    while (sum >> 16) sum = (sum & 0xFFFFU) + (sum >> 16);
    return (uint16_t)(~sum & 0xFFFFU);
}

static uint16_t transport_checksum(const uint8_t src_ip[4], const uint8_t dst_ip[4],
                                   uint8_t proto, const uint8_t *buf, uint32_t len) {
    uint32_t sum = 0;
    sum += ((uint32_t)src_ip[0] << 8) | src_ip[1];
    sum += ((uint32_t)src_ip[2] << 8) | src_ip[3];
    sum += ((uint32_t)dst_ip[0] << 8) | dst_ip[1];
    sum += ((uint32_t)dst_ip[2] << 8) | dst_ip[3];
    sum += proto;
    sum += len;
    uint32_t i = 0;
    while (i + 1U < len) {
        sum += ((uint32_t)buf[i] << 8) | buf[i + 1U];
        i += 2U;
    }
    if (i < len) sum += ((uint32_t)buf[i] << 8);
    while (sum >> 16) sum = (sum & 0xFFFFU) + (sum >> 16);
    return (uint16_t)(~sum & 0xFFFFU);
}

/* --- pbuf memory pool --- */
static pbuf_t *pbuf_alloc(uint16_t len) {
    if (len > PBUF_CAPACITY) return (pbuf_t *)0;
    for (uint32_t i = 0; i < PBUF_POOL_SIZE; i++) {
        if (!pbuf_pool[i].in_use) {
            pbuf_pool[i].in_use = 1;
            pbuf_pool[i].len = len;
            memset(pbuf_pool[i].data, 0, len);
            TELEM[9] = TELEM[9] + 1U;
            TELEM[11] = TELEM[11] + 1U;
            return &pbuf_pool[i];
        }
    }
    return (pbuf_t *)0;
}

static void pbuf_free(pbuf_t *p) {
    if (!p || !p->in_use) return;
    p->in_use = 0;
    p->len = 0;
    TELEM[10] = TELEM[10] + 1U;
    if (TELEM[11] > 0U) TELEM[11] = TELEM[11] - 1U;
}

/* --- FreeRTOS-style sys_mbox --- */
static void sys_mbox_post(uint32_t msg_type, uint32_t arg) {
    uint32_t next = (mbox_head + 1U) & (MBOX_CAPACITY - 1U);
    if (next == mbox_tail) return;
    sys_mbox[mbox_head].msg_type = msg_type;
    sys_mbox[mbox_head].arg = arg;
    mbox_head = next;
    TELEM[13] = TELEM[13] + 1U;
}

static int sys_mbox_tryfetch(tcpip_msg_t *out) {
    if (mbox_tail == mbox_head) return 0;
    out->msg_type = sys_mbox[mbox_tail].msg_type;
    out->arg = sys_mbox[mbox_tail].arg;
    mbox_tail = (mbox_tail + 1U) & (MBOX_CAPACITY - 1U);
    TELEM[14] = TELEM[14] + 1U;
    return 1;
}

/* --- MDIO & PHY Link Callback --- */
static uint16_t mdio_read(uint32_t phy_addr, uint32_t reg) {
    ETH_MACMIIAR = ((phy_addr & 0x1FU) << 11) | ((reg & 0x1FU) << 6) | 1U;
    while (ETH_MACMIIAR & 1U) {}
    return (uint16_t)(ETH_MACMIIDR & 0xFFFFU);
}

static void netif_link_callback(uint8_t up) {
    if (g_netif.link_up != up) {
        g_netif.link_up = up;
        TELEM[5] = up ? 1U : 0U;
        TELEM[6] = TELEM[6] + 1U;
    }
}

static void poll_phy_link(void) {
    /* Double-read BMSR (reg 1) to clear latched-low link status per IEEE 802.3 */
    (void)mdio_read(0U, 1U);
    uint16_t bmsr = mdio_read(0U, 1U);
    uint8_t up = (bmsr & 0x0004U) ? 1U : 0U;
    netif_link_callback(up);
}

/* --- Low-level netif TX/RX via ETH DMA descriptors --- */
static int netif_linkoutput(pbuf_t *p) {
    if (!p || p->len < 14U) return -1;
    uint32_t idx = tx_ring_idx;
    volatile uint32_t *desc = TX_RING_PTR + (idx * 4U);
    uint8_t *buf = (uint8_t *)(TX_BUFS_ADR + idx * 128U);
    uint16_t copy_len = p->len > 128U ? 128U : p->len;
    memcpy(buf, p->data, copy_len);

    desc[1] = copy_len;
    uint32_t tdes0 = 0xF0000000UL; /* OWN | IC | LS | FS */
    if (idx == 3U) tdes0 |= 0x00200000UL; /* TER */
    desc[0] = tdes0;
    ETH_DMATPDR = 1U;

    uint32_t status = desc[0];
    tx_ring_idx = (idx + 1U) & 3U;
    TELEM[7] = TELEM[7] + 1U;
    /* Check TDES0 ES (bit 15) or NC (bit 10) for link-down TX drop */
    if (status & 0x00008400UL) return -2;
    return 0;
}

static void build_ipv4_hdr(uint8_t *ip, uint16_t total_len, uint8_t proto, const uint8_t dst_ip[4]) {
    ip[0] = 0x45U;
    ip[1] = 0x00U;
    write_be16(ip + 2, total_len);
    ip_id_counter++;
    write_be16(ip + 4, ip_id_counter);
    ip[6] = 0x40U;
    ip[7] = 0x00U;
    ip[8] = 64U;
    ip[9] = proto;
    ip[10] = 0U;
    ip[11] = 0U;
    memcpy(ip + 12, g_netif.ip, 4U);
    memcpy(ip + 16, dst_ip, 4U);
    write_be16(ip + 10, checksum16(ip, 20U));
}

static int arp_send_request(const uint8_t target_ip[4]) {
    pbuf_t *p = pbuf_alloc(42U);
    if (!p) return -1;
    uint8_t *f = p->data;
    memset(f, 0xFF, 6U);
    memcpy(f + 6, g_netif.mac, 6U);
    f[12] = 0x08U; f[13] = 0x06U;
    f[14] = 0x00U; f[15] = 0x01U;
    f[16] = 0x08U; f[17] = 0x00U;
    f[18] = 6U;    f[19] = 4U;
    f[20] = 0x00U; f[21] = 0x01U;
    memcpy(f + 22, g_netif.mac, 6U);
    memcpy(f + 28, g_netif.ip, 4U);
    memcpy(f + 38, target_ip, 4U);
    TELEM[16] = TELEM[16] + 1U;
    int rc = netif_linkoutput(p);
    pbuf_free(p);
    return rc;
}

static int icmp_send_echo(const uint8_t dst_ip[4], uint16_t seq) {
    if (!g_arp.valid) return -1;
    pbuf_t *p = pbuf_alloc(50U);
    if (!p) return -1;
    uint8_t *f = p->data;
    memcpy(f, g_arp.mac, 6U);
    memcpy(f + 6, g_netif.mac, 6U);
    f[12] = 0x08U; f[13] = 0x00U;
    build_ipv4_hdr(f + 14, 36U, 1U, dst_ip);
    uint8_t *icmp = f + 34;
    icmp[0] = 8U; icmp[1] = 0U;
    write_be16(icmp + 4, 0x4007U);
    write_be16(icmp + 6, seq);
    icmp[8] = 'L'; icmp[9] = 'W'; icmp[10] = 'I'; icmp[11] = 'P';
    icmp[12] = 'P'; icmp[13] = 'I'; icmp[14] = 'N'; icmp[15] = 'G';
    write_be16(icmp + 2, checksum16(icmp, 16U));
    TELEM[19] = TELEM[19] + 1U;
    int rc = netif_linkoutput(p);
    pbuf_free(p);
    return rc;
}

static int udp_send_packet(const uint8_t dst_ip[4], uint16_t src_port, uint16_t dst_port,
                           const uint8_t *payload, uint16_t plen) {
    if (!g_arp.valid) return -1;
    uint16_t udp_len = (uint16_t)(8U + plen);
    uint16_t ip_len = (uint16_t)(20U + udp_len);
    pbuf_t *p = pbuf_alloc((uint16_t)(14U + ip_len));
    if (!p) return -1;
    uint8_t *f = p->data;
    memcpy(f, g_arp.mac, 6U);
    memcpy(f + 6, g_netif.mac, 6U);
    f[12] = 0x08U; f[13] = 0x00U;
    build_ipv4_hdr(f + 14, ip_len, 17U, dst_ip);
    uint8_t *u = f + 34;
    write_be16(u + 0, src_port);
    write_be16(u + 2, dst_port);
    write_be16(u + 4, udp_len);
    write_be16(u + 6, 0U);
    if (plen > 0U) memcpy(u + 8, payload, plen);
    uint16_t csum = transport_checksum(g_netif.ip, dst_ip, 17U, u, udp_len);
    if (csum == 0U) csum = 0xFFFFU;
    write_be16(u + 6, csum);
    TELEM[22] = TELEM[22] + 1U;
    int rc = netif_linkoutput(p);
    pbuf_free(p);
    return rc;
}

static int tcp_send_segment(uint32_t seq, uint32_t ack, uint8_t flags,
                            const uint8_t *payload, uint16_t plen) {
    if (!g_arp.valid) return -1;
    uint16_t tcp_len = (uint16_t)(20U + plen);
    uint16_t ip_len = (uint16_t)(20U + tcp_len);
    pbuf_t *p = pbuf_alloc((uint16_t)(14U + ip_len));
    if (!p) return -1;
    uint8_t *f = p->data;
    memcpy(f, g_arp.mac, 6U);
    memcpy(f + 6, g_netif.mac, 6U);
    f[12] = 0x08U; f[13] = 0x00U;
    build_ipv4_hdr(f + 14, ip_len, 6U, g_tcp.remote_ip);
    uint8_t *t = f + 34;
    write_be16(t + 0, g_tcp.local_port);
    write_be16(t + 2, g_tcp.remote_port);
    write_be32(t + 4, seq);
    write_be32(t + 8, ack);
    t[12] = 0x50U;
    t[13] = flags;
    write_be16(t + 14, 4096U);
    write_be16(t + 16, 0U);
    write_be16(t + 18, 0U);
    if (plen > 0U) memcpy(t + 20, payload, plen);
    uint16_t csum = transport_checksum(g_netif.ip, g_tcp.remote_ip, 6U, t, tcp_len);
    write_be16(t + 16, csum);
    TELEM[26] = TELEM[26] + 1U;
    int rc = netif_linkoutput(p);
    pbuf_free(p);
    return rc;
}

static void complete_active_cmd(uint32_t next_stage) {
    TELEM[1] = next_stage;
    TELEM[2] = 0U;
    TELEM[3] = TELEM[3] + 1U;
    active_cmd = 0U;
}

/* --- Protocol Input Demux --- */
static void arp_input(const uint8_t *f, uint16_t len) {
    if (len < 42U) return;
    uint16_t oper = read_be16(f + 20);
    if (oper == 2U && bytes_eq(f + 38, g_netif.ip, 4U)) {
        g_arp.valid = 1U;
        memcpy(g_arp.mac, f + 22, 6U);
        memcpy(g_arp.ip, f + 28, 4U);
        TELEM[17] = TELEM[17] + 1U;
        TELEM[18] = read_be32(g_arp.ip);
        if (arp_wait_reply) {
            arp_wait_reply = 0U;
            if (active_cmd == 1U) complete_active_cmd(2U);
        }
    }
}

static void icmp_input(const uint8_t *ip, uint16_t ip_len) {
    uint16_t ihl = (uint16_t)((ip[0] & 0x0FU) * 4U);
    if (ip_len < ihl + 8U) return;
    const uint8_t *icmp = ip + ihl;
    if (icmp[0] == 0U) {
        uint16_t seq = read_be16(icmp + 6);
        TELEM[20] = TELEM[20] + 1U;
        TELEM[21] = seq;
        if (icmp_wait_reply && seq == icmp_wait_seq) {
            icmp_wait_reply = 0U;
            if (active_cmd == 2U) {
                complete_active_cmd(3U);
            } else if (active_cmd == 7U) {
                /* Recovery stage: follow Ping with UDP Echo */
                const uint8_t msg[9] = {'L','W','I','P','-','R','E','C','1'};
                memcpy(expected_udp, msg, 9U);
                expected_udp_len = 9U;
                udp_wait_reply = 1U;
                (void)udp_send_packet(g_arp.ip, 5002U, 7000U, msg, 9U);
            }
        }
    }
}

static void udp_input(const uint8_t *ip, uint16_t ip_len) {
    uint16_t ihl = (uint16_t)((ip[0] & 0x0FU) * 4U);
    if (ip_len < ihl + 8U) return;
    const uint8_t *u = ip + ihl;
    uint16_t ulen = read_be16(u + 4);
    if (ulen < 8U || ihl + ulen > ip_len) return;
    uint16_t plen = (uint16_t)(ulen - 8U);
    TELEM[23] = TELEM[23] + 1U;
    if (udp_wait_reply && plen == expected_udp_len && bytes_eq(u + 8, expected_udp, plen)) {
        udp_wait_reply = 0U;
        TELEM[24] = TELEM[24] + 1U;
        if (active_cmd == 3U) complete_active_cmd(4U);
        else if (active_cmd == 7U) complete_active_cmd(8U);
    }
}

static void tcp_input(const uint8_t *ip, uint16_t ip_len) {
    uint16_t ihl = (uint16_t)((ip[0] & 0x0FU) * 4U);
    if (ip_len < ihl + 20U) return;
    const uint8_t *t = ip + ihl;
    uint16_t src_port = read_be16(t + 0);
    uint16_t dst_port = read_be16(t + 2);
    if (dst_port != g_tcp.local_port || src_port != g_tcp.remote_port) return;

    uint32_t seg_seq = read_be32(t + 4);
    uint32_t seg_ack = read_be32(t + 8);
    uint16_t doff = (uint16_t)(((t[12] >> 4) & 0x0FU) * 4U);
    uint8_t flags = t[13];
    if (doff < 20U || ihl + doff > ip_len) return;
    uint16_t plen = (uint16_t)(ip_len - ihl - doff);
    TELEM[27] = TELEM[27] + 1U;

    if (g_tcp.state == TCP_SYN_SENT && (flags & 0x12U) == 0x12U && seg_ack == g_tcp.snd_nxt + 1U) {
        g_tcp.snd_nxt += 1U;
        g_tcp.rcv_nxt = seg_seq + 1U;
        g_tcp.state = TCP_ESTABLISHED;
        g_tcp.retries = 0U;
        TELEM[25] = g_tcp.state;
        /* Complete 3-way handshake with ACK */
        (void)tcp_send_segment(g_tcp.snd_nxt, g_tcp.rcv_nxt, 0x10U, (const uint8_t *)0, 0U);
        /* Immediately transmit application payload */
        if (g_tcp.send_len > 0U) {
            g_tcp.last_tx_ms = sys_now_ms;
            (void)tcp_send_segment(g_tcp.snd_nxt, g_tcp.rcv_nxt, 0x18U, g_tcp.send_payload, g_tcp.send_len);
        }
        return;
    }

    if (g_tcp.state == TCP_ESTABLISHED && plen > 0U && seg_seq == g_tcp.rcv_nxt) {
        g_tcp.rcv_nxt += plen;
        if (seg_ack >= g_tcp.snd_nxt + g_tcp.send_len) {
            g_tcp.snd_nxt += g_tcp.send_len;
        }
        if (g_tcp.expect_echo && plen == g_tcp.send_len && bytes_eq(t + doff, g_tcp.send_payload, plen)) {
            g_tcp.echo_received = 1U;
            TELEM[30] = TELEM[30] + 1U;
        }
        /* ACK echoed data, then initiate clean FIN close */
        (void)tcp_send_segment(g_tcp.snd_nxt, g_tcp.rcv_nxt, 0x10U, (const uint8_t *)0, 0U);
        g_tcp.state = TCP_FIN_WAIT;
        g_tcp.last_tx_ms = sys_now_ms;
        g_tcp.retries = 0U;
        TELEM[25] = g_tcp.state;
        (void)tcp_send_segment(g_tcp.snd_nxt, g_tcp.rcv_nxt, 0x11U, (const uint8_t *)0, 0U);
        return;
    }

    if (g_tcp.state == TCP_FIN_WAIT && (flags & 0x01U)) {
        g_tcp.snd_nxt += 1U;
        g_tcp.rcv_nxt = seg_seq + 1U;
        (void)tcp_send_segment(g_tcp.snd_nxt, g_tcp.rcv_nxt, 0x10U, (const uint8_t *)0, 0U);
        g_tcp.state = TCP_CLOSED;
        TELEM[25] = g_tcp.state;
        TELEM[31] = TELEM[31] + 1U;
        if (active_cmd == 4U) complete_active_cmd(5U);
        else if (active_cmd == 5U) complete_active_cmd(6U);
    }
}

static void ethernet_input(pbuf_t *p) {
    if (!p || p->len < 14U) return;
    uint16_t et = read_be16(p->data + 12);
    if (et == 0x0806U) {
        arp_input(p->data, p->len);
    } else if (et == 0x0800U && p->len >= 34U) {
        uint16_t ip_tot = read_be16(p->data + 16);
        if (ip_tot > p->len - 14U) ip_tot = (uint16_t)(p->len - 14U);
        if (bytes_eq(p->data + 30, g_netif.ip, 4U)) {
            uint8_t proto = p->data[23];
            if (proto == 1U) icmp_input(p->data + 14, ip_tot);
            else if (proto == 17U) udp_input(p->data + 14, ip_tot);
            else if (proto == 6U) tcp_input(p->data + 14, ip_tot);
        }
    }
}

static void netif_poll_rx(void) {
    for (uint32_t guard = 0; guard < 8U; guard++) {
        uint32_t idx = rx_ring_idx;
        volatile uint32_t *desc = RX_RING_PTR + (idx * 4U);
        uint32_t rdes0 = desc[0];
        if (rdes0 & 0x80000000UL) break; /* Still DMA-owned */
        uint16_t fl = (uint16_t)((rdes0 >> 16) & 0x3FFFU);
        if (fl >= 14U && fl <= PBUF_CAPACITY) {
            pbuf_t *p = pbuf_alloc(fl);
            if (p) {
                const uint8_t *rxbuf = (const uint8_t *)desc[2];
                memcpy(p->data, rxbuf, fl);
                TELEM[8] = TELEM[8] + 1U;
                ethernet_input(p);
                pbuf_free(p);
            }
        }
        /* Recycle RX descriptor back to DMA */
        desc[0] = 0x80000000UL;
        rx_ring_idx = (idx + 1U) & 3U;
    }
}

/* --- Virtual-Time Timer Check (sys_check_timeouts) --- */
static void sys_check_timeouts(void) {
    TELEM[15] = TELEM[15] + 1U;
    if (sys_now_ms - last_link_poll_ms >= 10U) {
        last_link_poll_ms = sys_now_ms;
        poll_phy_link();
    }
    if (g_tcp.state == TCP_SYN_SENT || g_tcp.state == TCP_FIN_WAIT) {
        if (sys_now_ms - g_tcp.last_tx_ms >= g_tcp.rto_ms) {
            if (g_tcp.retries < g_tcp.max_retries) {
                g_tcp.retries++;
                g_tcp.last_tx_ms = sys_now_ms;
                TELEM[28] = TELEM[28] + 1U;
                if (g_tcp.state == TCP_SYN_SENT) {
                    (void)tcp_send_segment(g_tcp.snd_nxt, 0U, 0x02U, (const uint8_t *)0, 0U);
                } else {
                    (void)tcp_send_segment(g_tcp.snd_nxt, g_tcp.rcv_nxt, 0x11U, (const uint8_t *)0, 0U);
                }
            } else {
                /* Retries exhausted: timeout abort and release PCB */
                g_tcp.state = TCP_TIMED_OUT;
                TELEM[25] = g_tcp.state;
                TELEM[29] = TELEM[29] + 1U;
                if (active_cmd == 6U) complete_active_cmd(7U);
            }
        }
    }
}

static void start_tcp_session(uint16_t local_port, uint32_t iss, const uint8_t *payload,
                              uint16_t plen, uint32_t rto_ms, uint32_t max_retries) {
    g_tcp.state = TCP_SYN_SENT;
    g_tcp.local_port = local_port;
    g_tcp.remote_port = 7000U;
    memcpy(g_tcp.remote_ip, g_arp.ip, 4U);
    g_tcp.snd_nxt = iss;
    g_tcp.rcv_nxt = 0U;
    g_tcp.last_tx_ms = sys_now_ms;
    g_tcp.rto_ms = rto_ms;
    g_tcp.retries = 0U;
    g_tcp.max_retries = max_retries;
    g_tcp.expect_echo = (plen > 0U) ? 1U : 0U;
    g_tcp.echo_received = 0U;
    g_tcp.send_len = plen;
    if (plen > 0U) memcpy(g_tcp.send_payload, payload, plen);
    TELEM[25] = g_tcp.state;
    (void)tcp_send_segment(g_tcp.snd_nxt, 0U, 0x02U, (const uint8_t *)0, 0U);
}

static void dispatch_cmd(uint32_t cmd) {
    active_cmd = cmd;
    if (cmd == 1U) {
        const uint8_t target[4] = {192U, 168U, 1U, 20U};
        arp_wait_reply = 1U;
        (void)arp_send_request(target);
    } else if (cmd == 2U) {
        icmp_wait_reply = 1U;
        icmp_wait_seq = 101U;
        (void)icmp_send_echo(g_arp.ip, 101U);
    } else if (cmd == 3U) {
        const uint8_t msg[9] = {'L','W','I','P','-','U','D','P','1'};
        memcpy(expected_udp, msg, 9U);
        expected_udp_len = 9U;
        udp_wait_reply = 1U;
        (void)udp_send_packet(g_arp.ip, 5001U, 7000U, msg, 9U);
    } else if (cmd == 4U) {
        const uint8_t msg[9] = {'L','W','I','P','-','T','C','P','1'};
        start_tcp_session(49152U, 0x10001000UL, msg, 9U, 25U, 3U);
    } else if (cmd == 5U) {
        /* Host drops the first SYN; RTO timer triggers retransmission */
        const uint8_t msg[9] = {'L','W','I','P','-','R','T','X','1'};
        start_tcp_session(49153U, 0x20001000UL, msg, 9U, 20U, 3U);
    } else if (cmd == 6U) {
        /* Host has brought link down; poll link callback then run TCP timeout abort */
        poll_phy_link();
        start_tcp_session(49154U, 0x30001000UL, (const uint8_t *)0, 0U, 15U, 2U);
    } else if (cmd == 7U) {
        /* Host restored link; poll link callback then verify Ping + UDP recovery */
        poll_phy_link();
        icmp_wait_reply = 1U;
        icmp_wait_seq = 202U;
        (void)icmp_send_echo(g_arp.ip, 202U);
    } else {
        active_cmd = 0U;
        TELEM[2] = 0U;
    }
}

/* --- Interrupt Handlers --- */
void Default_Handler(void) {
    while (1) {}
}

void SysTick_Handler(void) {
    sys_now_ms++;
    TELEM[4] = sys_now_ms;
    if (sys_now_ms - last_tick_post_ms >= 5U) {
        last_tick_post_ms = sys_now_ms;
        sys_mbox_post(MSG_TIMER_TICK, sys_now_ms);
    }
}

void ETH_IRQHandler(void) {
    uint32_t sr = ETH_DMASR;
    if (sr & 0x00000040UL) { /* RS: Receive Status */
        sys_mbox_post(MSG_RX_READY, sr);
    }
    ETH_DMASR = sr & 0x0001FFFFUL;
}

static void init_eth_hardware(void) {
    ETH_DMABMR = 1U;
    while (ETH_DMABMR & 1U) {}

    for (uint32_t i = 0; i < 4U; i++) {
        volatile uint32_t *td = TX_RING_PTR + i * 4U;
        td[0] = (i == 3U) ? 0x00200000UL : 0U;
        td[1] = 0U;
        td[2] = TX_BUFS_ADR + i * 128U;
        td[3] = 0U;

        volatile uint32_t *rd = RX_RING_PTR + i * 4U;
        rd[0] = 0x80000000UL;
        rd[1] = 128U | ((i == 3U) ? 0x8000UL : 0U);
        rd[2] = RX_BUFS_ADR + i * 128U;
        rd[3] = 0U;
    }
    ETH_DMATDLAR = 0x20000400UL;
    ETH_DMARDLAR = 0x20000440UL;
    ETH_MACCR = 0x0000480CUL;  /* FES | DM | TE | RE */
    ETH_DMAIER = 0x000180C1UL; /* NISE | AISE | RBUIE | RIE | TIE */
    NVIC_ISER1 = 0x20000000UL; /* Enable IRQ 61 (ETH) */
    ETH_DMAOMR = 0x00002002UL; /* ST | SR */
}

void Reset_Handler(void) {
    for (uint32_t i = 0; i < 32U; i++) TELEM[i] = 0U;
    memset(pbuf_pool, 0, sizeof(pbuf_pool));
    mbox_head = 0U;
    mbox_tail = 0U;
    sys_now_ms = 0U;
    last_tick_post_ms = 0U;
    tx_ring_idx = 0U;
    rx_ring_idx = 0U;
    last_link_poll_ms = 0U;
    active_cmd = 0U;
    udp_wait_reply = 0U;
    icmp_wait_reply = 0U;
    arp_wait_reply = 0U;
    ip_id_counter = 0x1000U;
    memset(&g_arp, 0, sizeof(g_arp));
    memset(&g_tcp, 0, sizeof(g_tcp));

    /* Static IPv4 netif configuration */
    g_netif.mac[0] = 0x02U; g_netif.mac[1] = 0x00U; g_netif.mac[2] = 0x40U;
    g_netif.mac[3] = 0x7EU; g_netif.mac[4] = 0x01U; g_netif.mac[5] = 0x01U;
    g_netif.ip[0] = 192U; g_netif.ip[1] = 168U; g_netif.ip[2] = 1U; g_netif.ip[3] = 101U;
    g_netif.mask[0] = 255U; g_netif.mask[1] = 255U; g_netif.mask[2] = 255U; g_netif.mask[3] = 0U;
    g_netif.gw[0] = 192U; g_netif.gw[1] = 168U; g_netif.gw[2] = 1U; g_netif.gw[3] = 1U;
    g_netif.link_up = 0U;

    init_eth_hardware();
    poll_phy_link();

    /* Configure SysTick for 1 ms virtual time (72 MHz Renode STM32F4 SysTick) */
    SYST_RVR = 72000UL - 1UL;
    SYST_CVR = 0UL;
    SYST_CSR = 7UL; /* ENABLE | TICKINT | CLKSOURCE */

    TELEM[0] = 0x4C574950UL; /* "LWIP" */
    TELEM[1] = 1U;

    /* tcpip_thread main event loop */
    while (1) {
        TELEM[12] = TELEM[12] + 1U;
        tcpip_msg_t msg;
        while (sys_mbox_tryfetch(&msg)) {
            if (msg.msg_type == MSG_RX_READY) {
                netif_poll_rx();
            } else if (msg.msg_type == MSG_TIMER_TICK) {
                netif_poll_rx();
                sys_check_timeouts();
            }
        }
        /* Also drain any synchronous RX frames delivered immediately during TX */
        netif_poll_rx();

        if (active_cmd == 0U) {
            uint32_t cmd = TELEM[2];
            if (cmd != 0U) {
                dispatch_cmd(cmd);
            }
        }
    }
}
