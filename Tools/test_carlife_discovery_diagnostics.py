#!/usr/bin/env python3
"""Verify CarLife discovery diagnostics preserve its existing UDP discovery behavior."""
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
src = (ROOT / 'App/Protocols/CarLife/CarLifeOutput.swift').read_text()
start = src.index('    private func discover(peer: String? = nil)')
end = src.index('    // Some receivers query the phone on UDP 8999', start)
body = src[start:end]
for needle in (
    'socket(AF_INET, SOCK_DGRAM, 0)',
    'SO_BROADCAST',
    'F_SETFL, flags | O_NONBLOCK',
    'targets.append("255.255.255.255")',
    'targets.append(network.broadcast)',
    'targets.append(contentsOf: network.hosts)',
    'sendto(discoverySocket',
    'if sent == 1',
    'errnoCounts[code, default: 0] += 1',
    'failureSamples.count < 5',
    'CarLife discovery route snapshot:',
    'CarLife discovery UDP 7999 send report:',
):
    assert needle in body, needle
assert 'private var discoveryInterfaceLogged = false' in src
assert 'private var discoverySendReportLogged = false' in src
assert 'if !discoverySendReportLogged || (failures > 0 && !discoveryErrorLogged)' in body
assert 'discoveryInterfaceLogged = false' in src
assert 'CarLife stop: requested cancellation of' in src
assert 'CarLife stop: UDP 7999 discovery socket closed' in src
assert 'CarLife stop: UDP 8999 query socket closed' in src
assert 'timer.schedule(deadline: .now() + 0.2, repeating: 1)' in src
assert 'if ticks % 2 == 0' in src
# Diagnostics only: no interface binding, target narrowing, altered port or new discovery cadence.
assert 'IP_BOUND_IF' not in body and 'SO_BINDTODEVICE' not in body
assert 'static let discoveryPort: UInt16 = 7999' in src
assert 'static let ports: [UInt16] = [7240, 8240, 9240, 9241, 9242, 9340, 9440]' in src
print('PASS: CarLife UDP discovery route/error diagnostics, original 7999 targets, seven TCP ports and two-second beacon cadence retained')
