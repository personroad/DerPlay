from analyze_video_windows import summarize

lines = [
    'DerPlay video format evidence: raster=1920',
    'DerPlay video source-main H.264 window=5.0s ingressGapMaxMs=100.0 queuePeak=0 adaptMaxMs=0.3 drops=0',
    'DerPlay video source-main H.264 window=6.0s ingressGapMaxMs=200.0 queuePeak=0 adaptMaxMs=0.1 drops=0',
    'DerPlay video CarLife H.264 window=5.0s ingressGapMaxMs=20.0 queuePeak=2 localWrites=10 writeMaxMs=1.2 drops=waitingForReceiver:3',
    'DerPlay video CarLife H.264 window=5.0s ingressGapMaxMs=30.0 queuePeak=1 localWrites=5 writeMaxMs=0.2 drops=waitingForReceiver:2,writeFailed:1',
]
r = summarize(lines)
assert set(r) == {'source-main', 'CarLife'}
assert r['source-main']['windows'] == 2 and r['source-main']['ingress_gap_max_ms'] == 200
assert r['source-main']['stage_max_ms'] == {'adaptMaxMs': 0.3}
assert r['CarLife']['local_writes'] == 15 and r['CarLife']['queue_peak'] == 2
assert r['CarLife']['drops'] == {'waitingForReceiver': 5, 'writeFailed': 1}
assert summarize([]) == {}
print('PASS: independent mode aggregation, maxima, writes and drop counts')
