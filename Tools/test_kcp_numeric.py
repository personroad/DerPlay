#!/usr/bin/env python3
"""Production KCP translation unit: wraparound, bounded RTT and loss/retry."""
from pathlib import Path
import subprocess, tempfile, shutil
root = Path(__file__).resolve().parents[1]
source = r'''
#include <limits.h>
#include <stdint.h>
#include <string.h>
#include <assert.h>
#include "ikcp.c"
struct wire { ikcpcb *peer; int drop; int sent; };
static int transmit(const char *buf, int len, ikcpcb *kcp, void *user) {
    (void)kcp;
    struct wire *w = user; w->sent++;
    if (w->drop) { w->drop = 0; return 0; }
    assert(ikcp_input(w->peer, buf, len) == 0); return 0;
}
int main(void) {
    assert(sizeof(IINT32)==4);
    assert(_itimediff(0, UINT32_MAX)==1);
    assert(_itimediff(UINT32_MAX, 0)==-1);
    assert(_itimediff(0x80000000U, 0)==INT32_MIN);
    assert(_itimediff(0x7fffffffU, 0)==INT32_MAX);
    ikcpcb *a=ikcp_create(17,0);
    ikcp_update_ack(a,100); assert(a->rx_srtt==100 && a->rx_rttval==50 && a->rx_rto==300);
    ikcp_update_ack(a,140); assert(a->rx_srtt==105 && a->rx_rttval==47 && a->rx_rto==293);
    ikcp_update_ack(a,INT32_MAX); assert(a->rx_srtt>0 && a->rx_rttval>0 && a->rx_rto==60000);
    ikcp_update_ack(a,INT32_MAX); assert(a->rx_srtt>0 && a->rx_rttval>0 && a->rx_rto==60000);
    ikcp_release(a);
    struct wire ab={0}, ba={0};
    a=ikcp_create(19,&ab); ikcpcb *b=ikcp_create(19,&ba);
    ab.peer=b; ba.peer=a; ab.drop=1;
    ikcp_setoutput(a,transmit); ikcp_setoutput(b,transmit);
    ikcp_nodelay(a,1,10,2,1); ikcp_nodelay(b,1,10,2,1);
    a->snd_una=a->snd_nxt=b->rcv_nxt=UINT32_MAX;
    const char msg[]="wrap and retransmit"; char recv[128]; int got=0;
    assert(ikcp_send(a,msg,sizeof msg)>=0);
    for (unsigned i=0;i<200;i++) {
        IUINT32 now=UINT32_MAX-100U+i*10U;
        ikcp_update(a,now); ikcp_update(b,now);
        if (!got && ikcp_recv(b,recv,sizeof recv)==sizeof msg) {assert(!memcmp(recv,msg,sizeof msg)); got=1;}
    }
    assert(got && ab.sent>=2 && ba.sent>=1 && ikcp_waitsnd(a)==0 && a->snd_nxt==0 && b->rcv_nxt==0);
    ikcp_release(a); ikcp_release(b);
    return 0;
}
'''
with tempfile.TemporaryDirectory() as tmp:
    t=Path(tmp); (t/'test.c').write_text(source)
    cc=shutil.which('clang')
    if not cc: raise RuntimeError('clang required')
    subprocess.run([cc,'-std=c99','-O1','-Werror=shorten-64-to-32','-fsanitize=undefined','-fno-sanitize-recover=undefined','-I',str(root/'App'),str(t/'test.c'),'-o',str(t/'test')],check=True)
    subprocess.run([str(t/'test')],check=True)
print('PASS: production KCP numeric warnings, RTT bounds, 32-bit time/sequence wrap and retransmit/ACK under UBSan')
