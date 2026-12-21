/*
 * STM32F407-Studio Real Firmware MQTT 3.1.1 & Modbus TCP Client (v0.35.2 · Build 149)
 *
 * Drives the STM32F407 ETH MAC/DMA peripheral (0x40028000) directly over a real
 * Ethernet II -> ARP -> IPv4 -> TCP byte-stream stack to communicate with:
 *   - XYDMQTTBroker      at 192.168.1.50:1883
 *   - XYDModbusTCPServer at 192.168.1.60:502
 *
 * All client protocol logic (CONNECT/SUB/PUB QoS0 & QoS1/DUP retransmit/PING/
 * split & coalesced TCP segments/reconnect, Modbus MBAP TID matching/FC03/FC06/
 * split & coalesced MBAP/PLC busy 0x06/bad PID rejection/net task shutdown)
 * runs on the Cortex-M4 MCU.
 *
 * SRAM layout (no .data section; .bss starts at 0x20001000):
 *   0x20000000 .. 0x2000007F : 32-word telemetry block (magic 0x4D514D42 "MQMB")
 *   0x20000080 .. 0x2000008F : 4-word host command mailbox (cmd, seq, arg0, arg1)
 *   0x20000400 .. 0x2000043F : 4 x 16B TX DMA descriptors
 *   0x20000440 .. 0x2000047F : 4 x 16B RX DMA descriptors
 *   0x20000600 .. 0x20000BFF : DMA frame buffers (4x256B TX + 4x256B RX)
 */

#include <stdint.h>

/* ---- Telemetry & Command Mailbox ---- */
#define TELEM_BASE    0x20000000u
#define TELEM         ((volatile uint32_t *)TELEM_BASE)
#define CMD_BASE      0x20000080u
#define CMD_REG       ((volatile uint32_t *)CMD_BASE)

#define T_MAGIC            0
#define T_PHASE            1
#define T_CMD_SEQ          2
#define T_CMD_DONE         3
#define T_MQTT_CONN        4
#define T_MQTT_SUBACK      5
#define T_MQTT_QOS0_TX     6
#define T_MQTT_QOS1_TX     7
#define T_MQTT_QOS1_ACK    8
#define T_MQTT_QOS1_RETX   9
#define T_MQTT_RX_MATCH   10
#define T_MQTT_SPLIT_TX   11
#define T_MQTT_COAL_TX    12
#define T_MQTT_RECONN     13
#define T_MQTT_PINGRESP   14
#define T_MB_READ_OK      15
#define T_MB_HR0          16
#define T_MB_HR1          17
#define T_MB_HR2          18
#define T_MB_WRITE_OK     19
#define T_MB_SPLIT_OK     20
#define T_MB_COAL_OK      21
#define T_MB_BUSY_EXC     22
#define T_MB_BAD_PID      23
#define T_MB_TID_MATCH    24
#define T_MB_TID_MISMATCH 25
#define T_NET_ENABLED     26
#define T_ARP_MASK        27
#define T_RX_FRAMES       28
#define T_TX_FRAMES       29
#define T_HEARTBEAT       30
#define T_LAST_ERROR      31

/* ---- STM32F407 ETH MAC/DMA & Core Registers ---- */
#define ETH_BASE      0x40028000u
#define ETH_MACCR     (*(volatile uint32_t *)(ETH_BASE + 0x0000u))
#define ETH_MACA0HR   (*(volatile uint32_t *)(ETH_BASE + 0x0040u))
#define ETH_MACA0LR   (*(volatile uint32_t *)(ETH_BASE + 0x0044u))
#define ETH_DMABMR    (*(volatile uint32_t *)(ETH_BASE + 0x1000u))
#define ETH_DMATPDR   (*(volatile uint32_t *)(ETH_BASE + 0x1004u))
#define ETH_DMARPDR   (*(volatile uint32_t *)(ETH_BASE + 0x1008u))
#define ETH_DMARDLAR  (*(volatile uint32_t *)(ETH_BASE + 0x100Cu))
#define ETH_DMATDLAR  (*(volatile uint32_t *)(ETH_BASE + 0x1010u))
#define ETH_DMASR     (*(volatile uint32_t *)(ETH_BASE + 0x1014u))
#define ETH_DMAOMR    (*(volatile uint32_t *)(ETH_BASE + 0x1018u))
#define ETH_DMAIER    (*(volatile uint32_t *)(ETH_BASE + 0x101Cu))

#define SYST_CSR      (*(volatile uint32_t *)0xE000E010u)
#define SYST_RVR      (*(volatile uint32_t *)0xE000E014u)
#define SYST_CVR      (*(volatile uint32_t *)0xE000E018u)
#define NVIC_ISER1    (*(volatile uint32_t *)0xE000E104u)

#define DMA_RING_COUNT 4u
#define DMA_BUF_SIZE   256u
#define TX_DESC_BASE   0x20000400u
#define RX_DESC_BASE   0x20000440u
#define TX_BUF_BASE    0x20000600u
#define RX_BUF_BASE    0x20000800u

typedef struct {
    volatile uint32_t des0;
    volatile uint32_t des1;
    volatile uint32_t des2;
    volatile uint32_t des3;
} EthDesc;

#define TX_DESC ((EthDesc *)TX_DESC_BASE)
#define RX_DESC ((EthDesc *)RX_DESC_BASE)

typedef struct {
    uint8_t  peer_ip[4];
    uint8_t  peer_mac[6];
    uint16_t local_port;
    uint16_t remote_port;
    uint32_t snd_nxt;
    uint32_t rcv_nxt;
    uint8_t  established;
    uint8_t  ack_seen;
    uint8_t  rx_buf[256];
    uint16_t rx_len;
} TcpSock;

/* Zero-initialized .bss globals */
static volatile uint32_t g_ticks;
static volatile uint32_t g_eth_irq_flag;
static uint32_t g_tx_idx;
static uint32_t g_rx_idx;
static uint16_t g_ip_id;
static uint8_t  g_my_mac[6];
static uint8_t  g_my_ip[4];
static uint8_t  g_mqtt_ip[4];
static uint8_t  g_mqtt_mac[6];
static uint8_t  g_modbus_ip[4];
static uint8_t  g_modbus_mac[6];
static uint8_t  g_arp_mask;
static uint8_t  g_net_enabled;
static TcpSock  g_mqtt_sock;
static TcpSock  g_modbus_sock;
static uint8_t  g_tx_frame[256];

static uint16_t rd16(const uint8_t *p) { return (uint16_t)(((uint16_t)p[0] << 8) | p[1]); }
static uint32_t rd32(const uint8_t *p) {
    return ((uint32_t)p[0] << 24) | ((uint32_t)p[1] << 16) | ((uint32_t)p[2] << 8) | p[3];
}
static void wr16(uint8_t *p, uint16_t v) { p[0] = (uint8_t)(v >> 8); p[1] = (uint8_t)(v & 0xFFu); }
static void wr32(uint8_t *p, uint32_t v) {
    p[0] = (uint8_t)(v >> 24); p[1] = (uint8_t)(v >> 16);
    p[2] = (uint8_t)(v >> 8);  p[3] = (uint8_t)(v & 0xFFu);
}

static void mem_copy(uint8_t *dst, const uint8_t *src, uint32_t n) {
    for (uint32_t i = 0; i < n; i++) dst[i] = src[i];
}
static void mem_zero(uint8_t *dst, uint32_t n) {
    for (uint32_t i = 0; i < n; i++) dst[i] = 0;
}
static int ip_eq(const uint8_t *a, const uint8_t *b) {
    return a[0] == b[0] && a[1] == b[1] && a[2] == b[2] && a[3] == b[3];
}

static uint16_t checksum16(const uint8_t *buf, uint32_t len) {
    uint32_t sum = 0;
    uint32_t i = 0;
    while (i + 1u < len) {
        sum += ((uint32_t)buf[i] << 8) | buf[i + 1u];
        i += 2u;
    }
    if (i < len) sum += (uint32_t)buf[i] << 8;
    while (sum >> 16) sum = (sum & 0xFFFFu) + (sum >> 16);
    return (uint16_t)(~sum & 0xFFFFu);
}

static uint16_t tcp_checksum(const uint8_t *src_ip, const uint8_t *dst_ip, const uint8_t *seg, uint32_t len) {
    uint32_t sum = 0;
    sum += ((uint32_t)src_ip[0] << 8) | src_ip[1];
    sum += ((uint32_t)src_ip[2] << 8) | src_ip[3];
    sum += ((uint32_t)dst_ip[0] << 8) | dst_ip[1];
    sum += ((uint32_t)dst_ip[2] << 8) | dst_ip[3];
    sum += 6u;
    sum += len;
    uint32_t i = 0;
    while (i + 1u < len) {
        sum += ((uint32_t)seg[i] << 8) | seg[i + 1u];
        i += 2u;
    }
    if (i < len) sum += (uint32_t)seg[i] << 8;
    while (sum >> 16) sum = (sum & 0xFFFFu) + (sum >> 16);
    return (uint16_t)(~sum & 0xFFFFu);
}

static void eth_init(void) {
    for (uint32_t i = 0; i < DMA_RING_COUNT; i++) {
        TX_DESC[i].des0 = (1u << 20); /* TCH */
        TX_DESC[i].des1 = 0;
        TX_DESC[i].des2 = TX_BUF_BASE + i * DMA_BUF_SIZE;
        TX_DESC[i].des3 = TX_DESC_BASE + ((i + 1u) % DMA_RING_COUNT) * 16u;

        RX_DESC[i].des0 = (1u << 31); /* OWN */
        RX_DESC[i].des1 = (1u << 14) | DMA_BUF_SIZE; /* RCH | RBS1 */
        RX_DESC[i].des2 = RX_BUF_BASE + i * DMA_BUF_SIZE;
        RX_DESC[i].des3 = RX_DESC_BASE + ((i + 1u) % DMA_RING_COUNT) * 16u;
    }
    g_tx_idx = 0;
    g_rx_idx = 0;
    ETH_MACA0HR = ((uint32_t)g_my_mac[5] << 8) | g_my_mac[4];
    ETH_MACA0LR = ((uint32_t)g_my_mac[3] << 24) | ((uint32_t)g_my_mac[2] << 16)
                | ((uint32_t)g_my_mac[1] << 8) | g_my_mac[0];
    ETH_DMABMR = 0x00000001u;
    ETH_DMARDLAR = RX_DESC_BASE;
    ETH_DMATDLAR = TX_DESC_BASE;
    ETH_DMAIER = (1u << 16) | (1u << 6) | (1u << 0); /* NISE | RIE | TIE */
    ETH_MACCR = (1u << 14) | (1u << 11) | (1u << 3) | (1u << 2); /* FES | DM | TE | RE */
    ETH_DMAOMR = (1u << 13) | (1u << 1); /* ST | SR */
    NVIC_ISER1 = (1u << (61u - 32u));
}

static void eth_send(const uint8_t *frame, uint32_t len) {
    if (!g_net_enabled || len < 14u || len > DMA_BUF_SIZE) return;
    EthDesc *d = &TX_DESC[g_tx_idx];
    uint8_t *buf = (uint8_t *)(TX_BUF_BASE + g_tx_idx * DMA_BUF_SIZE);
    mem_copy(buf, frame, len);
    d->des1 = len & 0x1FFFu;
    d->des0 = (1u << 31) | (1u << 30) | (1u << 29) | (1u << 28) | (1u << 20); /* OWN|IC|LS|FS|TCH */
    g_tx_idx = (g_tx_idx + 1u) % DMA_RING_COUNT;
    TELEM[T_TX_FRAMES] = TELEM[T_TX_FRAMES] + 1u;
    ETH_DMATPDR = 1u;
}

static void send_arp_request(const uint8_t *target_ip) {
    uint8_t f[42];
    for (int i = 0; i < 6; i++) f[i] = 0xFFu;
    mem_copy(f + 6, g_my_mac, 6);
    f[12] = 0x08; f[13] = 0x06;
    f[14] = 0x00; f[15] = 0x01;
    f[16] = 0x08; f[17] = 0x00;
    f[18] = 6;    f[19] = 4;
    f[20] = 0x00; f[21] = 0x01;
    mem_copy(f + 22, g_my_mac, 6);
    mem_copy(f + 28, g_my_ip, 4);
    mem_zero(f + 32, 6);
    mem_copy(f + 38, target_ip, 4);
    eth_send(f, 42);
}

static void send_tcp_seg(TcpSock *s, uint8_t flags, const uint8_t *payload, uint16_t plen) {
    uint16_t tcp_len = (uint16_t)(20u + plen);
    uint16_t ip_len = (uint16_t)(20u + tcp_len);
    uint32_t total = 14u + ip_len;
    if (total > sizeof(g_tx_frame)) return;
    mem_zero(g_tx_frame, total);
    mem_copy(g_tx_frame, s->peer_mac, 6);
    mem_copy(g_tx_frame + 6, g_my_mac, 6);
    g_tx_frame[12] = 0x08; g_tx_frame[13] = 0x00;

    uint8_t *ip = g_tx_frame + 14;
    ip[0] = 0x45;
    wr16(ip + 2, ip_len);
    g_ip_id++;
    wr16(ip + 4, g_ip_id);
    ip[6] = 0x40;
    ip[8] = 64;
    ip[9] = 6;
    mem_copy(ip + 12, g_my_ip, 4);
    mem_copy(ip + 16, s->peer_ip, 4);
    wr16(ip + 10, checksum16(ip, 20));

    uint8_t *tcp = ip + 20;
    wr16(tcp + 0, s->local_port);
    wr16(tcp + 2, s->remote_port);
    wr32(tcp + 4, s->snd_nxt);
    wr32(tcp + 8, s->rcv_nxt);
    tcp[12] = 0x50;
    tcp[13] = flags;
    wr16(tcp + 14, 0x1000u);
    if (plen > 0) mem_copy(tcp + 20, payload, plen);
    wr16(tcp + 16, tcp_checksum(g_my_ip, s->peer_ip, tcp, tcp_len));

    if (flags & 0x02u) s->snd_nxt += 1u;
    if (flags & 0x01u) s->snd_nxt += 1u;
    s->snd_nxt += plen;
    eth_send(g_tx_frame, total);
}

static void handle_tcp_rx(TcpSock *s, const uint8_t *tcp, uint16_t tcp_len) {
    if (tcp_len < 20u) return;
    uint16_t sport = rd16(tcp + 0);
    uint16_t dport = rd16(tcp + 2);
    if (sport != s->remote_port || dport != s->local_port) return;
    uint32_t seq = rd32(tcp + 4);
    uint16_t doff = (uint16_t)(((tcp[12] >> 4) & 0x0Fu) * 4u);
    if (doff < 20u || doff > tcp_len) return;
    uint8_t flags = tcp[13];
    uint16_t plen = (uint16_t)(tcp_len - doff);

    if ((flags & 0x12u) == 0x12u) { /* SYN+ACK */
        s->rcv_nxt = seq + 1u;
        s->established = 1u;
        send_tcp_seg(s, 0x10u, 0, 0);
        return;
    }
    if (flags & 0x10u) {
        s->ack_seen = 1u;
    }
    if (plen > 0u) {
        if (seq == s->rcv_nxt) {
            uint16_t avail = (uint16_t)(sizeof(s->rx_buf) - s->rx_len);
            uint16_t copy_n = plen < avail ? plen : avail;
            if (copy_n > 0u) {
                mem_copy(s->rx_buf + s->rx_len, tcp + doff, copy_n);
                s->rx_len = (uint16_t)(s->rx_len + copy_n);
            }
            s->rcv_nxt += plen;
        }
        send_tcp_seg(s, 0x10u, 0, 0);
    }
    if (flags & 0x01u) { /* FIN */
        s->rcv_nxt += 1u;
        s->established = 0u;
        send_tcp_seg(s, 0x10u, 0, 0);
    }
}

static void poll_rx_once(void) {
    if (!g_net_enabled) return;
    for (uint32_t n = 0; n < DMA_RING_COUNT; n++) {
        EthDesc *d = &RX_DESC[g_rx_idx];
        if (d->des0 & (1u << 31)) break; /* still owned by DMA */
        uint32_t flen = (d->des0 >> 16) & 0x3FFFu;
        const uint8_t *f = (const uint8_t *)(RX_BUF_BASE + g_rx_idx * DMA_BUF_SIZE);
        TELEM[T_RX_FRAMES] = TELEM[T_RX_FRAMES] + 1u;

        if (flen >= 42u && f[12] == 0x08 && f[13] == 0x06) {
            uint16_t oper = rd16(f + 20);
            if (oper == 2u) {
                if (ip_eq(f + 28, g_mqtt_ip)) {
                    mem_copy(g_mqtt_mac, f + 22, 6);
                    g_arp_mask |= 1u;
                    TELEM[T_ARP_MASK] = g_arp_mask;
                }
                if (ip_eq(f + 28, g_modbus_ip)) {
                    mem_copy(g_modbus_mac, f + 22, 6);
                    g_arp_mask |= 2u;
                    TELEM[T_ARP_MASK] = g_arp_mask;
                }
            }
        } else if (flen >= 34u && f[12] == 0x08 && f[13] == 0x00) {
            uint16_t ihl = (uint16_t)((f[14] & 0x0Fu) * 4u);
            uint16_t ip_tot = rd16(f + 16);
            if (ihl >= 20u && ip_tot >= ihl + 20u && f[14 + 9] == 6u) {
                uint16_t tcp_len = (uint16_t)(ip_tot - ihl);
                if (14u + ip_tot <= flen) {
                    if (ip_eq(f + 26, g_mqtt_ip)) {
                        handle_tcp_rx(&g_mqtt_sock, f + 14 + ihl, tcp_len);
                    } else if (ip_eq(f + 26, g_modbus_ip)) {
                        handle_tcp_rx(&g_modbus_sock, f + 14 + ihl, tcp_len);
                    }
                }
            }
        }

        d->des0 = (1u << 31); /* return to DMA */
        g_rx_idx = (g_rx_idx + 1u) % DMA_RING_COUNT;
        ETH_DMARPDR = 1u;
    }
}

static void spin_poll(uint32_t loops) {
    for (uint32_t i = 0; i < loops; i++) {
        poll_rx_once();
        __asm__ volatile ("nop");
    }
}

static int tcp_connect(TcpSock *s, const uint8_t *ip, const uint8_t *mac, uint16_t lport, uint16_t rport, uint32_t iss) {
    mem_zero((uint8_t *)s, sizeof(*s));
    mem_copy(s->peer_ip, ip, 4);
    mem_copy(s->peer_mac, mac, 6);
    s->local_port = lport;
    s->remote_port = rport;
    s->snd_nxt = iss;
    s->rcv_nxt = 0;
    send_tcp_seg(s, 0x02u, 0, 0); /* SYN */
    for (uint32_t i = 0; i < 4000u; i++) {
        poll_rx_once();
        if (s->established) return 1;
    }
    return 0;
}

static int wait_rx_bytes(TcpSock *s, uint16_t min_len, uint32_t max_iters) {
    for (uint32_t i = 0; i < max_iters; i++) {
        poll_rx_once();
        if (s->rx_len >= min_len) return 1;
    }
    return 0;
}

static void consume_rx(TcpSock *s, uint16_t n) {
    if (n >= s->rx_len) {
        s->rx_len = 0;
        return;
    }
    uint16_t rem = (uint16_t)(s->rx_len - n);
    for (uint16_t i = 0; i < rem; i++) s->rx_buf[i] = s->rx_buf[n + i];
    s->rx_len = rem;
}

/* ---- MQTT 3.1.1 Packet Builders ---- */
static uint16_t build_mqtt_connect(uint8_t *out, const char *cid, uint8_t clean_session) {
    uint16_t clen = 0;
    while (cid[clen]) clen++;
    uint16_t rem = (uint16_t)(10u + 2u + clen);
    uint16_t idx = 0;
    out[idx++] = 0x10u;
    out[idx++] = (uint8_t)rem;
    out[idx++] = 0x00u; out[idx++] = 0x04u;
    out[idx++] = 'M'; out[idx++] = 'Q'; out[idx++] = 'T'; out[idx++] = 'T';
    out[idx++] = 0x04u; /* MQTT 3.1.1 */
    out[idx++] = clean_session ? 0x02u : 0x00u;
    out[idx++] = 0x00u; out[idx++] = 60u; /* KeepAlive 60s */
    wr16(out + idx, clen); idx += 2u;
    for (uint16_t i = 0; i < clen; i++) out[idx++] = (uint8_t)cid[i];
    return idx;
}

static uint16_t build_mqtt_subscribe(uint8_t *out, uint16_t pid, const char *filter, uint8_t qos) {
    uint16_t flen = 0;
    while (filter[flen]) flen++;
    uint16_t rem = (uint16_t)(2u + 2u + flen + 1u);
    uint16_t idx = 0;
    out[idx++] = 0x82u;
    out[idx++] = (uint8_t)rem;
    wr16(out + idx, pid); idx += 2u;
    wr16(out + idx, flen); idx += 2u;
    for (uint16_t i = 0; i < flen; i++) out[idx++] = (uint8_t)filter[i];
    out[idx++] = qos;
    return idx;
}

static uint16_t build_mqtt_publish(uint8_t *out, const char *topic, const char *payload, uint8_t qos, uint8_t dup, uint16_t pid) {
    uint16_t tlen = 0, plen = 0;
    while (topic[tlen]) tlen++;
    while (payload[plen]) plen++;
    uint16_t rem = (uint16_t)(2u + tlen + (qos > 0u ? 2u : 0u) + plen);
    uint16_t idx = 0;
    out[idx++] = (uint8_t)(0x30u | ((dup & 1u) << 3) | ((qos & 3u) << 1));
    out[idx++] = (uint8_t)rem;
    wr16(out + idx, tlen); idx += 2u;
    for (uint16_t i = 0; i < tlen; i++) out[idx++] = (uint8_t)topic[i];
    if (qos > 0u) {
        wr16(out + idx, pid); idx += 2u;
    }
    for (uint16_t i = 0; i < plen; i++) out[idx++] = (uint8_t)payload[i];
    return idx;
}

/* Parse all complete MQTT control packets currently in g_mqtt_sock.rx_buf */
static void drain_mqtt_rx(uint8_t *saw_connack, uint8_t *saw_suback, uint16_t *puback_pid, uint8_t *saw_pingresp) {
    while (g_mqtt_sock.rx_len >= 2u) {
        uint8_t b0 = g_mqtt_sock.rx_buf[0];
        uint8_t rem = g_mqtt_sock.rx_buf[1];
        uint16_t total = (uint16_t)(2u + rem);
        if (g_mqtt_sock.rx_len < total) break;
        uint8_t ptype = (uint8_t)(b0 >> 4);
        if (ptype == 2u && rem == 2u && g_mqtt_sock.rx_buf[3] == 0u) {
            if (saw_connack) *saw_connack = 1u;
        } else if (ptype == 9u && rem >= 3u) {
            if (saw_suback) *saw_suback = 1u;
            TELEM[T_MQTT_SUBACK] = TELEM[T_MQTT_SUBACK] + 1u;
        } else if (ptype == 4u && rem == 2u) {
            uint16_t pid = rd16(g_mqtt_sock.rx_buf + 2);
            if (puback_pid) *puback_pid = pid;
            TELEM[T_MQTT_QOS1_ACK] = TELEM[T_MQTT_QOS1_ACK] + 1u;
        } else if (ptype == 3u) {
            TELEM[T_MQTT_RX_MATCH] = TELEM[T_MQTT_RX_MATCH] + 1u;
        } else if (ptype == 13u && rem == 0u) {
            if (saw_pingresp) *saw_pingresp = 1u;
            TELEM[T_MQTT_PINGRESP] = TELEM[T_MQTT_PINGRESP] + 1u;
        }
        consume_rx(&g_mqtt_sock, total);
    }
}

/* ---- Modbus TCP MBAP Frame Builders ---- */
static uint16_t build_mbap_fc03(uint8_t *out, uint16_t tid, uint8_t uid, uint16_t start, uint16_t count) {
    wr16(out + 0, tid);
    wr16(out + 2, 0x0000u);
    wr16(out + 4, 6u);
    out[6] = uid;
    out[7] = 0x03u;
    wr16(out + 8, start);
    wr16(out + 10, count);
    return 12u;
}

static uint16_t build_mbap_fc06(uint8_t *out, uint16_t tid, uint8_t uid, uint16_t addr, uint16_t val) {
    wr16(out + 0, tid);
    wr16(out + 2, 0x0000u);
    wr16(out + 4, 6u);
    out[6] = uid;
    out[7] = 0x06u;
    wr16(out + 8, addr);
    wr16(out + 10, val);
    return 12u;
}

static int read_mbap_frame(uint8_t *dst, uint16_t *out_len) {
    for (uint32_t i = 0; i < 4000u; i++) {
        poll_rx_once();
        if (g_modbus_sock.rx_len >= 7u) {
            uint16_t mlen = rd16(g_modbus_sock.rx_buf + 4);
            uint16_t total = (uint16_t)(6u + mlen);
            if (total <= 256u && g_modbus_sock.rx_len >= total) {
                mem_copy(dst, g_modbus_sock.rx_buf, total);
                consume_rx(&g_modbus_sock, total);
                *out_len = total;
                return 1;
            }
        }
    }
    return 0;
}

/* ---- Command Handlers ---- */
static void cmd_mqtt_basic_and_framing(void) {
    uint8_t pkt[128];
    uint8_t connack = 0, suback = 0, pingresp = 0;
    uint16_t puback_pid = 0;

    if (!tcp_connect(&g_mqtt_sock, g_mqtt_ip, g_mqtt_mac, 41001u, 1883u, 0x10000001u)) {
        TELEM[T_LAST_ERROR] = 0x101u; return;
    }
    /* CONNECT */
    uint16_t len = build_mqtt_connect(pkt, "stm32f407-node-01", 0u);
    send_tcp_seg(&g_mqtt_sock, 0x18u, pkt, len);
    for (uint32_t i = 0; i < 4000u && !connack; i++) { poll_rx_once(); drain_mqtt_rx(&connack, 0, 0, 0); }
    if (!connack) { TELEM[T_LAST_ERROR] = 0x102u; return; }
    TELEM[T_MQTT_CONN] = 1u;

    /* SUBSCRIBE stm32/cmd/# QoS 1 */
    len = build_mqtt_subscribe(pkt, 1u, "stm32/cmd/#", 1u);
    send_tcp_seg(&g_mqtt_sock, 0x18u, pkt, len);
    for (uint32_t i = 0; i < 4000u && !suback; i++) { poll_rx_once(); drain_mqtt_rx(0, &suback, 0, 0); }
    if (!suback) { TELEM[T_LAST_ERROR] = 0x103u; return; }

    /* PUBLISH QoS 0 matching subscription (triggers broker loopback delivery) */
    uint32_t rx_before = TELEM[T_MQTT_RX_MATCH];
    len = build_mqtt_publish(pkt, "stm32/cmd/boot", "OK", 0u, 0u, 0u);
    send_tcp_seg(&g_mqtt_sock, 0x18u, pkt, len);
    TELEM[T_MQTT_QOS0_TX] = TELEM[T_MQTT_QOS0_TX] + 1u;
    for (uint32_t i = 0; i < 4000u && TELEM[T_MQTT_RX_MATCH] == rx_before; i++) { poll_rx_once(); drain_mqtt_rx(0, 0, 0, 0); }

    /* PUBLISH QoS 1 expecting PUBACK(PID=2) */
    len = build_mqtt_publish(pkt, "stm32/telemetry/temp", "25.4", 1u, 0u, 2u);
    send_tcp_seg(&g_mqtt_sock, 0x18u, pkt, len);
    TELEM[T_MQTT_QOS1_TX] = TELEM[T_MQTT_QOS1_TX] + 1u;
    for (uint32_t i = 0; i < 4000u && puback_pid != 2u; i++) { poll_rx_once(); drain_mqtt_rx(0, 0, &puback_pid, 0); }
    if (puback_pid != 2u) { TELEM[T_LAST_ERROR] = 0x104u; return; }

    /* Split packet (拆包): 1 PUBLISH split across 2 TCP segments */
    rx_before = TELEM[T_MQTT_RX_MATCH];
    len = build_mqtt_publish(pkt, "stm32/cmd/split", "SPLIT_OK", 0u, 0u, 0u);
    g_mqtt_sock.ack_seen = 0u;
    send_tcp_seg(&g_mqtt_sock, 0x18u, pkt, 6u);
    for (uint32_t i = 0; i < 2000u && !g_mqtt_sock.ack_seen; i++) poll_rx_once();
    send_tcp_seg(&g_mqtt_sock, 0x18u, pkt + 6u, (uint16_t)(len - 6u));
    TELEM[T_MQTT_QOS0_TX] = TELEM[T_MQTT_QOS0_TX] + 1u;
    for (uint32_t i = 0; i < 4000u && TELEM[T_MQTT_RX_MATCH] == rx_before; i++) { poll_rx_once(); drain_mqtt_rx(0, 0, 0, 0); }
    if (TELEM[T_MQTT_RX_MATCH] > rx_before) TELEM[T_MQTT_SPLIT_TX] = TELEM[T_MQTT_SPLIT_TX] + 1u;

    /* Coalesced packet (粘包): PINGREQ + PUBLISH in 1 TCP segment */
    rx_before = TELEM[T_MQTT_RX_MATCH];
    pkt[0] = 0xC0u; pkt[1] = 0x00u; /* PINGREQ */
    uint16_t plen2 = build_mqtt_publish(pkt + 2, "stm32/cmd/coal", "COAL_OK", 0u, 0u, 0u);
    send_tcp_seg(&g_mqtt_sock, 0x18u, pkt, (uint16_t)(2u + plen2));
    TELEM[T_MQTT_QOS0_TX] = TELEM[T_MQTT_QOS0_TX] + 1u;
    for (uint32_t i = 0; i < 4000u && (!pingresp || TELEM[T_MQTT_RX_MATCH] == rx_before); i++) {
        poll_rx_once();
        drain_mqtt_rx(0, 0, 0, &pingresp);
    }
    if (pingresp && TELEM[T_MQTT_RX_MATCH] > rx_before) TELEM[T_MQTT_COAL_TX] = TELEM[T_MQTT_COAL_TX] + 1u;
}

static void cmd_mqtt_puback_loss_retransmit(void) {
    uint8_t pkt[96];
    uint16_t puback_pid = 0;
    uint16_t len = build_mqtt_publish(pkt, "stm32/telemetry/ack", "RETRY", 1u, 0u, 3u);
    send_tcp_seg(&g_mqtt_sock, 0x18u, pkt, len);
    TELEM[T_MQTT_QOS1_TX] = TELEM[T_MQTT_QOS1_TX] + 1u;

    /* Wait briefly for PUBACK; broker was instructed to drop first PUBACK */
    for (uint32_t i = 0; i < 600u && puback_pid != 3u; i++) {
        poll_rx_once();
        drain_mqtt_rx(0, 0, &puback_pid, 0);
    }
    if (puback_pid != 3u) {
        /* Retransmit with DUP=1 */
        len = build_mqtt_publish(pkt, "stm32/telemetry/ack", "RETRY", 1u, 1u, 3u);
        send_tcp_seg(&g_mqtt_sock, 0x18u, pkt, len);
        TELEM[T_MQTT_QOS1_RETX] = TELEM[T_MQTT_QOS1_RETX] + 1u;
        for (uint32_t i = 0; i < 4000u && puback_pid != 3u; i++) {
            poll_rx_once();
            drain_mqtt_rx(0, 0, &puback_pid, 0);
        }
    }
    if (puback_pid != 3u) TELEM[T_LAST_ERROR] = 0x201u;
}

static void cmd_mqtt_disconnect_and_reconnect(void) {
    uint8_t pkt[96];
    uint8_t connack = 0, pingresp = 0;
    /* Unexpected drop via TCP RST triggers broker OnTcpClosed(unexpected=true) + LWT */
    send_tcp_seg(&g_mqtt_sock, 0x04u, 0, 0);
    g_mqtt_sock.established = 0u;
    TELEM[T_MQTT_CONN] = 0u;
    spin_poll(200u);

    /* Reconnect on a fresh ephemeral port with cleanSession=0 */
    if (!tcp_connect(&g_mqtt_sock, g_mqtt_ip, g_mqtt_mac, 41002u, 1883u, 0x10020001u)) {
        TELEM[T_LAST_ERROR] = 0x301u; return;
    }
    uint16_t len = build_mqtt_connect(pkt, "stm32f407-node-01", 0u);
    send_tcp_seg(&g_mqtt_sock, 0x18u, pkt, len);
    for (uint32_t i = 0; i < 4000u && !connack; i++) { poll_rx_once(); drain_mqtt_rx(&connack, 0, 0, 0); }
    if (!connack) { TELEM[T_LAST_ERROR] = 0x302u; return; }
    TELEM[T_MQTT_CONN] = 1u;
    TELEM[T_MQTT_RECONN] = TELEM[T_MQTT_RECONN] + 1u;

    /* Verify keepalive PINGREQ/PINGRESP after reconnect */
    pkt[0] = 0xC0u; pkt[1] = 0x00u;
    send_tcp_seg(&g_mqtt_sock, 0x18u, pkt, 2u);
    for (uint32_t i = 0; i < 4000u && !pingresp; i++) { poll_rx_once(); drain_mqtt_rx(0, 0, 0, &pingresp); }
    if (!pingresp) TELEM[T_LAST_ERROR] = 0x303u;
}

static void cmd_modbus_normal_split_coalesced(void) {
    uint8_t req[32], resp[64];
    uint16_t rlen = 0;

    if (!tcp_connect(&g_modbus_sock, g_modbus_ip, g_modbus_mac, 42001u, 502u, 0x20000001u)) {
        TELEM[T_LAST_ERROR] = 0x401u; return;
    }

    /* 1) FC 0x03 Read Holding Registers 0..2 (TID=0x0011) */
    uint16_t len = build_mbap_fc03(req, 0x0011u, 1u, 0u, 3u);
    send_tcp_seg(&g_modbus_sock, 0x18u, req, len);
    if (!read_mbap_frame(resp, &rlen) || rlen < 15u) { TELEM[T_LAST_ERROR] = 0x402u; return; }
    if (rd16(resp) == 0x0011u && rd16(resp + 2) == 0u && resp[7] == 0x03u) {
        TELEM[T_MB_TID_MATCH] = TELEM[T_MB_TID_MATCH] + 1u;
        TELEM[T_MB_HR0] = rd16(resp + 9);
        TELEM[T_MB_HR1] = rd16(resp + 11);
        TELEM[T_MB_HR2] = rd16(resp + 13);
        TELEM[T_MB_READ_OK] = TELEM[T_MB_READ_OK] + 1u;
    } else {
        TELEM[T_MB_TID_MISMATCH] = TELEM[T_MB_TID_MISMATCH] + 1u;
    }

    /* 2) FC 0x06 Write Holding Register[2] = 1555 (TID=0x0012) */
    len = build_mbap_fc06(req, 0x0012u, 1u, 2u, 1555u);
    send_tcp_seg(&g_modbus_sock, 0x18u, req, len);
    if (!read_mbap_frame(resp, &rlen) || rlen < 12u) { TELEM[T_LAST_ERROR] = 0x403u; return; }
    if (rd16(resp) == 0x0012u && rd16(resp + 2) == 0u && resp[7] == 0x06u && rd16(resp + 10) == 1555u) {
        TELEM[T_MB_TID_MATCH] = TELEM[T_MB_TID_MATCH] + 1u;
        TELEM[T_MB_WRITE_OK] = TELEM[T_MB_WRITE_OK] + 1u;
    } else {
        TELEM[T_MB_TID_MISMATCH] = TELEM[T_MB_TID_MISMATCH] + 1u;
    }

    /* 3) Split MBAP frame (拆包): 5 bytes + 7 bytes (TID=0x0013) */
    len = build_mbap_fc03(req, 0x0013u, 1u, 2u, 1u);
    g_modbus_sock.ack_seen = 0u;
    send_tcp_seg(&g_modbus_sock, 0x18u, req, 5u);
    for (uint32_t i = 0; i < 2000u && !g_modbus_sock.ack_seen; i++) poll_rx_once();
    send_tcp_seg(&g_modbus_sock, 0x18u, req + 5u, 7u);
    if (!read_mbap_frame(resp, &rlen) || rlen < 11u) { TELEM[T_LAST_ERROR] = 0x404u; return; }
    if (rd16(resp) == 0x0013u && rd16(resp + 2) == 0u && resp[7] == 0x03u && rd16(resp + 9) == 1555u) {
        TELEM[T_MB_TID_MATCH] = TELEM[T_MB_TID_MATCH] + 1u;
        TELEM[T_MB_SPLIT_OK] = TELEM[T_MB_SPLIT_OK] + 1u;
    } else {
        TELEM[T_MB_TID_MISMATCH] = TELEM[T_MB_TID_MISMATCH] + 1u;
    }

    /* 4) Coalesced MBAP frames (粘包): 2 x 12-byte FC03 frames in 1 TCP segment */
    build_mbap_fc03(req, 0x0014u, 1u, 0u, 1u);
    build_mbap_fc03(req + 12, 0x0015u, 1u, 1u, 1u);
    send_tcp_seg(&g_modbus_sock, 0x18u, req, 24u);
    uint8_t ok1 = 0, ok2 = 0;
    if (read_mbap_frame(resp, &rlen) && rlen >= 11u && rd16(resp) == 0x0014u && rd16(resp + 9) == 5000u) {
        TELEM[T_MB_TID_MATCH] = TELEM[T_MB_TID_MATCH] + 1u; ok1 = 1u;
    }
    if (read_mbap_frame(resp, &rlen) && rlen >= 11u && rd16(resp) == 0x0015u && rd16(resp + 9) == 250u) {
        TELEM[T_MB_TID_MATCH] = TELEM[T_MB_TID_MATCH] + 1u; ok2 = 1u;
    }
    if (ok1 && ok2) TELEM[T_MB_COAL_OK] = TELEM[T_MB_COAL_OK] + 1u;
    else TELEM[T_LAST_ERROR] = 0x405u;
}

static void cmd_modbus_busy_exception(void) {
    uint8_t req[16], resp[32];
    uint16_t rlen = 0;
    build_mbap_fc03(req, 0x0021u, 1u, 0u, 1u);
    send_tcp_seg(&g_modbus_sock, 0x18u, req, 12u);
    if (!read_mbap_frame(resp, &rlen) || rlen < 9u) { TELEM[T_LAST_ERROR] = 0x501u; return; }
    if (rd16(resp) == 0x0021u && rd16(resp + 2) == 0u && resp[7] == 0x83u && resp[8] == 0x06u) {
        TELEM[T_MB_TID_MATCH] = TELEM[T_MB_TID_MATCH] + 1u;
        TELEM[T_MB_BUSY_EXC] = TELEM[T_MB_BUSY_EXC] + 1u;
    } else {
        TELEM[T_LAST_ERROR] = 0x502u;
    }
}

static void cmd_modbus_bad_protocol_and_close(void) {
    uint8_t req[16], resp[32];
    uint16_t rlen = 0;
    build_mbap_fc03(req, 0x0022u, 1u, 0u, 1u);
    send_tcp_seg(&g_modbus_sock, 0x18u, req, 12u);
    if (!read_mbap_frame(resp, &rlen) || rlen < 9u) { TELEM[T_LAST_ERROR] = 0x601u; return; }
    if (rd16(resp + 2) != 0x0000u) {
        /* Firmware strictly rejects non-zero Modbus Protocol ID */
        TELEM[T_MB_BAD_PID] = TELEM[T_MB_BAD_PID] + 1u;
    } else {
        TELEM[T_LAST_ERROR] = 0x602u;
    }
    /* Clean TCP FIN close */
    send_tcp_seg(&g_modbus_sock, 0x11u, 0, 0);
    spin_poll(200u);
}

static void cmd_stop_network_task(void) {
    g_net_enabled = 0u;
    TELEM[T_NET_ENABLED] = 0u;
    ETH_DMAOMR = 0u;
    ETH_MACCR = 0u;
}

void SysTick_Handler(void) {
    g_ticks++;
    TELEM[T_HEARTBEAT] = g_ticks;
}

void ETH_IRQHandler(void) {
    uint32_t sr = ETH_DMASR;
    ETH_DMASR = sr & 0x0001FFFFu;
    g_eth_irq_flag = 1u;
}

void Default_Handler(void) {
    while (1) { __asm__ volatile ("nop"); }
}

void Reset_Handler(void) {
    for (uint32_t i = 0; i < 32u; i++) TELEM[i] = 0u;
    for (uint32_t i = 0; i < 4u; i++) CMD_REG[i] = 0u;

    g_my_mac[0] = 0x02; g_my_mac[1] = 0x00; g_my_mac[2] = 0x40;
    g_my_mac[3] = 0x7E; g_my_mac[4] = 0x01; g_my_mac[5] = 0x01;
    g_my_ip[0] = 192; g_my_ip[1] = 168; g_my_ip[2] = 1; g_my_ip[3] = 101;
    g_mqtt_ip[0] = 192; g_mqtt_ip[1] = 168; g_mqtt_ip[2] = 1; g_mqtt_ip[3] = 50;
    g_modbus_ip[0] = 192; g_modbus_ip[1] = 168; g_modbus_ip[2] = 1; g_modbus_ip[3] = 60;
    g_arp_mask = 0u;
    g_net_enabled = 1u;
    g_ip_id = 0x3520u;

    TELEM[T_MAGIC] = 0x4D514D42u; /* "MQMB" */
    TELEM[T_NET_ENABLED] = 1u;

    SYST_RVR = 168000u - 1u;
    SYST_CVR = 0u;
    SYST_CSR = 7u;

    eth_init();

    /* Phase 0: Resolve ARP for MQTT Broker (.50) and Modbus TCP Server (.60) */
    for (uint32_t attempt = 0; attempt < 8u && g_arp_mask != 3u; attempt++) {
        if ((g_arp_mask & 1u) == 0u) send_arp_request(g_mqtt_ip);
        if ((g_arp_mask & 2u) == 0u) send_arp_request(g_modbus_ip);
        spin_poll(600u);
    }
    TELEM[T_PHASE] = 1u;

    uint32_t last_seq = 0u;
    while (1) {
        if (g_net_enabled) {
            poll_rx_once();
        }
        uint32_t seq = CMD_REG[1];
        if (seq != last_seq && seq != 0u) {
            uint32_t cmd = CMD_REG[0];
            last_seq = seq;
            TELEM[T_CMD_SEQ] = seq;
            switch (cmd) {
                case 1u: cmd_mqtt_basic_and_framing(); break;
                case 2u: cmd_mqtt_puback_loss_retransmit(); break;
                case 3u: cmd_mqtt_disconnect_and_reconnect(); break;
                case 4u: cmd_modbus_normal_split_coalesced(); break;
                case 5u: cmd_modbus_busy_exception(); break;
                case 6u: cmd_modbus_bad_protocol_and_close(); break;
                case 7u: cmd_stop_network_task(); break;
                default: break;
            }
            TELEM[T_PHASE] = cmd + 1u;
            TELEM[T_CMD_DONE] = seq;
        }
        __asm__ volatile ("nop");
    }
}
