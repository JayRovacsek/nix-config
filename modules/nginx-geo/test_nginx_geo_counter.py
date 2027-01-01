#!/usr/bin/env python3
"""Unit tests for the nginx-geo counter daemon (``nginx_geo_counter.py``).

Plain ``unittest`` only — no pytest, no third-party packages. Runs fully
offline; the single real-database smoke test is skipped (with a reason) when
the ``geolite-legacy`` store path is absent on this machine.

Scratch files are created under ``<repo>/.tmp`` (never the system temp
directories), per the repository conventions.
"""

from __future__ import annotations

import glob
import json
import os
import random
import re
import shutil
import struct
import sys
import tempfile
import threading
import unittest
import urllib.error
import urllib.request

HERE = os.path.dirname(os.path.abspath(__file__))
if HERE not in sys.path:
    sys.path.insert(0, HERE)

import nginx_geo_counter as ngx  # noqa: E402

REPO_ROOT = os.path.dirname(os.path.dirname(HERE))
SCRATCH_DIR = os.path.join(REPO_ROOT, ".tmp", "nginx-geo-tests")


def real_dat_path():
    """Locate the packaged geolite-legacy GeoIP.dat, if it is on this machine."""
    override = os.environ.get("NGINX_GEO_REAL_DAT")
    candidates = []
    if override:
        candidates.append(override)
    candidates.extend(sorted(glob.glob("/nix/store/*-geolite-legacy-*/share/GeoIP/GeoIP.dat")))
    for cand in candidates:
        if os.path.isfile(cand):
            return cand
    return None


REAL_DAT = real_dat_path()


# ---------------------------------------------------------------------------
# Synthetic .dat fixture builder
#
# Mirrors the legacy layout documented in the module docstring of
# nginx_geo_counter.py (derived from libGeoIP 1.5.1, MaxMind legacy format):
# a densely packed array of 6-byte nodes (two little-endian 24-bit child
# references, byte offset = index * 6); a reference at or above COUNTRY_BEGIN
# marks a leaf whose value encodes a country id (leaf - COUNTRY_BEGIN).
# ---------------------------------------------------------------------------

LEAF_MARKER = ngx.COUNTRY_BEGIN


def leaf_id(spec):
    """Return the numeric country id for a code (or pass through a raw int id)."""
    if isinstance(spec, int):
        return spec
    idx = ngx.LIBGEOIP_COUNTRY_CODES.index(spec)
    assert idx > 0, f"{spec!r} must not sit at index 0"
    return idx


def _pack(value):
    return value.to_bytes(3, "little")


def _build_fixture_bytes():
    """Serialise FIXTURE_DESC into bytes; root occupies node slot 0."""
    slots = {}
    next_free = [1]  # root pinned at 0; internal nodes allocate upwards

    def emit(desc, slot):
        if desc[0] == "leaf":
            return LEAF_MARKER + leaf_id(desc[1])
        # Reserve BOTH child slots before recursing: descendant subtrees bump
        # next_free as they allocate, so late reservation would collide.
        left_slot = next_free[0]
        next_free[0] += 1
        right_slot = next_free[0]
        next_free[0] += 1
        left = emit(desc[1], left_slot)
        right = emit(desc[2], right_slot)
        slots[slot] = (left, right)
        return slot

    root_value = emit(FIXTURE_DESC, 0)
    max_idx = max(slots) if slots else 0
    buf = bytearray((max_idx + 1) * 6)
    for slot, (left, right) in slots.items():
        off = slot * 6
        buf[off : off + 3] = _pack(left)
        buf[off + 3 : off + 6] = _pack(right)
    # Faithful trailer: FF FF FF followed by the edition-type byte (1 =
    # GEOIP_COUNTRY_EDITION), mirroring real GeoLite legacy distributions.
    buf.extend(b"\xff\xff\xff")
    buf.extend(bytes([ngx.COUNTRY_EDITION_TYPE]))
    return bytes(buf), root_value


FIXTURE_DESC = (
    "node",
    # bit 31 == 0  -> descend (0.0.0.0/1)
    (
        "node",
        # bit 30 == 0 -> descend (0.0.0.0/2)
        (
            "node",
            # bit 29 == 0 -> exact-match AU leaf
            ("leaf", "AU"),
            # bit 29 == 1 -> multi-octet chain below
            (
                "node",
                # bit 28 == 0 -> descend two more octets-worth of bits
                (
                    "node",
                    # bit 27 == 0 -> descend into the GB/DE discriminator
                    (
                        "node",
                        # bit 26 == 0 -> GB, bit 26 == 1 -> DE
                        ("leaf", "GB"),
                        ("leaf", "DE"),
                    ),
                    # bit 27 == 1 -> FR
                    ("leaf", "FR"),
                ),
                # bit 28 == 1 -> IT
                ("leaf", "IT"),
            ),
        ),
        # bit 30 == 1 -> CN
        ("leaf", "CN"),
    ),
    # bit 31 == 1 -> unmapped leaf (raw id 0 == "--" in the frozen table);
    # exercises miss/wildcard branching.
    ("leaf", 0),
)


def expected_country_for(byte_string):
    """Independent miniature walker over FIXTURE_DESC (not the production code)."""
    ip = struct.unpack("!I", byte_string)[0]
    desc = FIXTURE_DESC
    for depth in range(31, -1, -1):
        if desc[0] == "leaf":
            code = desc[1]
            if isinstance(code, int):
                code = ngx.LIBGEOIP_COUNTRY_CODES[code]
            return None if code in ngx.NON_COUNTED_CODES else code
        bit = (ip >> depth) & 1
        desc = desc[1] if bit == 0 else desc[2]
    code = desc[1]
    if isinstance(code, int):
        code = ngx.LIBGEOIP_COUNTRY_CODES[code]
    return None if code in ngx.NON_COUNTED_CODES else code


class ScratchTestCase(unittest.TestCase):
    """Base class providing a per-test directory inside <repo>/.tmp."""

    def setUp(self):
        os.makedirs(SCRATCH_DIR, exist_ok=True)
        self.scratch = tempfile.mkdtemp(prefix=self.id() + "-", dir=SCRATCH_DIR)

    def tearDown(self):
        shutil.rmtree(self.scratch, ignore_errors=True)


# ---------------------------------------------------------------------------
# Task 2: trie reader
# ---------------------------------------------------------------------------


class TestReaderFixture(ScratchTestCase):
    def _write_and_open(self, payload):
        path = os.path.join(self.scratch, "synthetic.dat")
        with open(path, "wb") as fh:
            fh.write(payload)
        return ngx.GeoIpDatabase(path)

    def test_resolves_exact_match_leaf(self):
        payload, _ = _build_fixture_bytes()
        db = self._write_and_open(payload)
        # bits 31..29 == 001 -> the /2-descent lands on CN at bit 30 == 1.
        self.assertEqual(db.resolve_country("64.0.0.1"), "CN")

    def test_multi_octet_chain_and_sibling_leaves(self):
        payload, _ = _build_fixture_bytes()
        db = self._write_and_open(payload)
        # Per-descendant probes chosen against the first-octet bit layout:
        # 8  -> 000..... : short-circuits at bit 29 == 0 (AU)
        # 33 -> 00100001 : bit 29 == 1, deepest chain -> GB
        # 36 -> 00100100 : one bit deeper discriminator -> DE
        # 40 -> 00101000 : bit 27 == 1 -> FR
        # 48 -> 00110000 : bit 28 == 1 -> IT
        self.assertEqual(db.resolve_country("8.8.8.8"), "AU")
        self.assertEqual(db.resolve_country("33.1.1.1"), "GB")
        self.assertEqual(db.resolve_country("36.0.0.1"), "DE")
        self.assertEqual(db.resolve_country("40.0.0.1"), "FR")
        self.assertEqual(db.resolve_country("48.0.0.1"), "IT")
        self.assertEqual(db.resolve_country("32.0.0.1"), "GB")

    def test_wildcard_branch_maps_to_miss(self):
        payload, _ = _build_fixture_bytes()
        db = self._write_and_open(payload)
        # bit 31 == 1 selects the '--' leaf: must drop, never inflate a country.
        self.assertIsNone(db.resolve_country("200.1.1.1"))

    def test_matches_independent_walk_for_every_octet_boundary_ip(self):
        payload, _ = _build_fixture_bytes()
        db = self._write_and_open(payload)
        rng = random.Random(1234)
        for _ in range(64):
            ip = ".".join(str(rng.randrange(256)) for _ in range(4))
            packed = struct.pack("!4B", *[int(o) for o in ip.split(".")])
            with self.subTest(ip=ip):
                self.assertEqual(db.resolve_country(ip), expected_country_for(packed))

    def test_malformed_magic_rejected(self):
        # A short blob carrying neither the trailing FF FF FF marker nor a
        # plausible tree must raise ValueError rather than return garbage.
        for junk in (b"", b"GEO\x00\x00", b"\xff" * 3, b"not a geolite database at all"):
            with self.subTest(junk=junk):
                with self.assertRaises(ValueError):
                    self._write_and_open(junk)

    def test_truncated_input_raises(self):
        payload, _ = _build_fixture_bytes()
        for cut in (4, 11, len(payload) // 2, len(payload) - 5):
            truncated = payload[:cut]
            with self.subTest(cut=cut):
                with self.assertRaises(ValueError):
                    self._write_and_open(truncated)

    def test_corrupt_child_reference_raises(self):
        payload, _ = _build_fixture_bytes()
        # Smash the root's left child into an absurd out-of-range reference.
        # Construction alone cannot cheaply prove whole-tree integrity, so the
        # guard fires when a lookup actually descends through the smash.
        smashed = bytearray(payload)
        smashed[0:3] = _pack(0x00FEFEFE)
        path = os.path.join(self.scratch, "smashed.dat")
        with open(path, "wb") as fh:
            fh.write(bytes(smashed))
        db = ngx.GeoIpDatabase(path)
        with self.assertRaises(ValueError):
            db.resolve_country("8.8.8.8")  # bit 31 == 0 -> descends into the smash

    def test_invalid_addresses_return_none(self):
        payload, _ = _build_fixture_bytes()
        db = self._write_and_open(payload)
        for bad in ("", "not.an.ip", "300.1.1.1", "::1", "fd00::1", "10.0.0.1"):
            with self.subTest(bad=bad):
                self.assertIsNone(db.resolve_country(bad))

    def test_every_countable_code_has_a_centroid(self):
        # Exhaustive parity: every code the frozen table can resolve to (minus
        # the excluded pseudo-codes) must have a centroid entry, so a missing
        # centroid can never silently demote a real country to a debug-log
        # drop inside resolve_country().
        countable = {c for c in ngx.LIBGEOIP_COUNTRY_CODES if c not in ngx.NON_COUNTED_CODES}
        missing = sorted(countable - set(ngx.COUNTRY_CENTROIDS))
        self.assertEqual(
            missing,
            [],
            f"countries without centroids (would be demoted to drops): {missing}",
        )


class TestRealDatabaseSmoke(unittest.TestCase):
    """Manual-grade smoke test; skipped when the store path is absent."""

    @unittest.skipIf(REAL_DAT is None, "geolite-legacy GeoIP.dat not present on this machine")
    def test_random_public_ips_resolve_or_drop_cleanly(self):
        db = ngx.GeoIpDatabase(REAL_DAT)
        rng = random.Random(20261220)
        resolved = 0
        tried = 0
        seen = set()
        while tried < 500:
            a = rng.choice(
                [
                    rng.randrange(1, 10),
                    rng.randrange(11, 99),
                    rng.randrange(100, 224),
                    rng.randrange(1, 224),
                ]
            )
            quad = [rng.randrange(256) for _ in range(3)]
            ip = f"{a}.{quad[0]}.{quad[1]}.{quad[2]}"
            if ngx.INTERNAL_IP_RE.match(ip):
                continue  # sampling targets PUBLIC addresses only
            tried += 1
            country = db.resolve_country(ip)
            if country is None:
                continue
            self.assertRegex(country, r"^[A-Z]{2}$")
            self.assertIn(country, ngx.COUNTRY_CENTROIDS)
            seen.add(country)
            resolved += 1
        pct = 100.0 * resolved / tried
        print(
            f"[smoke] real-db: {resolved}/{tried} random public IPs resolved "
            f"({pct:.1f}%), {len(seen)} distinct countries observed"
        )
        self.assertGreaterEqual(resolved, 450, "expected ≥90% nominal resolution")

    @unittest.skipIf(REAL_DAT is None, "geolite-legacy GeoIP.dat not present on this machine")
    def test_fuzz_shape_invariants(self):
        db = ngx.GeoIpDatabase(REAL_DAT)
        rng = random.Random(7)
        for _ in range(500):
            packed = bytes(rng.randrange(256) for _ in range(4))
            ip = ".".join(str(b) for b in packed)
            if ngx.INTERNAL_IP_RE.match(ip):
                continue
            country = db.resolve_country(ip)
            self.assertTrue(country is None or re.fullmatch(r"[A-Z]{2}", country))


# ---------------------------------------------------------------------------
# Task 3: geohash encoder
# ---------------------------------------------------------------------------


def brute_force_geohash(lat, lng, precision):
    """Canonical reference: recursive bounding-box bisection (independent code)."""
    lat_lo, lat_hi = -90.0, 90.0
    lng_lo, lng_hi = -180.0, 180.0
    out = []
    bit = 0
    chunk = 0
    even_bit = True  # longitude carries the first (most significant) bit
    for _ in range(precision * 5):
        if even_bit:
            mid = (lng_lo + lng_hi) / 2.0
            if lng >= mid:
                chunk = chunk * 2 + 1
                lng_lo = mid
            else:
                chunk = chunk * 2
                lng_hi = mid
        else:
            mid = (lat_lo + lat_hi) / 2.0
            if lat >= mid:
                chunk = chunk * 2 + 1
                lat_lo = mid
            else:
                chunk = chunk * 2
                lat_hi = mid
        even_bit = not even_bit
        bit += 1
        if bit == 5:
            out.append(ngx.BASE32_ALPHABET[chunk])
            bit = 0
            chunk = 0
    return "".join(out)


class TestGeohash(unittest.TestCase):
    def test_known_corner_vectors(self):
        # (0,0) and the southern/western corner are standard sanity vectors.
        self.assertEqual(ngx.encode_geohash(0.0, 0.0, 5), "s0000")
        self.assertEqual(ngx.encode_geohash(-90.0, -180.0, 5), "00000")

    def test_precision_honoured(self):
        for precision in (1, 3, 5, 7):
            gh = ngx.encode_geohash(51.5074, -0.1278, precision)
            self.assertEqual(len(gh), precision)
            self.assertTrue(all(ch in ngx.BASE32_ALPHABET for ch in gh))

    def test_round_trip_contains_point(self):
        rng = random.Random(99)
        pts = [(0.0, 0.0), (51.5074, -0.1278), (-33.8688, 151.2093), (-89.999, 179.999), (-90.0, -180.0)]
        pts += [(rng.uniform(-89.9, 89.9), rng.uniform(-179.9, 179.9)) for _ in range(120)]
        for lat, lng in pts:
            gh = ngx.encode_geohash(lat, lng, 5)
            lo_lat, lo_lng, hi_lat, hi_lng = ngx.decode_geohash(gh)
            with self.subTest(point=(lat, lng)):
                self.assertLessEqual(lo_lat, lat)
                self.assertLess(lat, hi_lat)
                self.assertLessEqual(lo_lng, lng)
                self.assertLess(lng, hi_lng)

    def test_agrees_with_independent_bisection(self):
        rng = random.Random(4242)
        cases = [(0.0, 0.0), (12.34, -56.78), (-89.999, 179.999)]
        cases += [(rng.uniform(-90, 90), rng.uniform(-180, 180)) for _ in range(80)]
        for lat, lng in cases:
            with self.subTest(point=(lat, lng)):
                self.assertEqual(ngx.encode_geohash(lat, lng, 6), brute_force_geohash(lat, lng, 6))

    def test_decode_round_trips_bbox(self):
        # Frozen vectors are asserted against the independent bisection
        # reference elsewhere; here we lock decode<->encode consistency and
        # bbox orientation (incl. the southern/western hemispheres).
        gh = ngx.encode_geohash(-33.8688, 151.2093, 5)  # Sydney
        lo_lat, lo_lng, hi_lat, hi_lng = ngx.decode_geohash(gh)
        self.assertLess(lo_lat, hi_lat)
        self.assertLess(lo_lng, hi_lng)
        self.assertLessEqual(lo_lat, -33.8688)
        self.assertLessEqual(lo_lng, 151.2093)
        # Stability: re-encoding the bbox centre reproduces the same hash.
        mid = ((lo_lat + hi_lat) / 2.0, (lo_lng + hi_lng) / 2.0)
        self.assertEqual(ngx.encode_geohash(mid[0], mid[1], len(gh)), gh)


# ---------------------------------------------------------------------------
# Task 4: log tailer + state persistence
# ---------------------------------------------------------------------------


def make_access_line(remote_addr, server_name="example.org", status=200):
    return json.dumps(
        {
            "time_local": "[20/Dec/2026:10:00:00 +0000]",
            "remote_addr": remote_addr,
            "method": "GET",
            "uri": "/",
            "server_name": server_name,
            "status": status,
        }
    ).encode("utf-8")


class TestTailer(ScratchTestCase):
    def _state_path(self):
        return os.path.join(self.scratch, "state.json")

    def _fresh_db(self):
        payload, _ = _build_fixture_bytes()
        db_path = os.path.join(self.scratch, "synthetic.dat")
        with open(db_path, "wb") as fh:
            fh.write(payload)
        return ngx.GeoIpDatabase(db_path)

    def test_first_run_replays_whole_file(self):
        log_path = os.path.join(self.scratch, "access.log")
        with open(log_path, "wb") as fh:
            fh.write(b"".join(make_access_line(ip) + b"\n" for ip in ("8.8.8.8", "33.1.1.1", "8.8.4.4")))
        tailer = ngx.LogTailer(self._fresh_db(), log_path, self._state_path())
        state = tailer.run_pass()
        self.assertEqual(state["totals"], {"AU": 2, "GB": 1})
        self.assertEqual(state["offset"], os.path.getsize(log_path))

    def test_subsequent_runs_count_only_appended_bytes(self):
        log_path = os.path.join(self.scratch, "access.log")
        with open(log_path, "wb") as fh:
            fh.write(make_access_line("8.8.8.8") + b"\n")
        tailer = ngx.LogTailer(self._fresh_db(), log_path, self._state_path())
        tailer.run_pass()
        with open(log_path, "ab") as fh:
            fh.write(make_access_line("33.1.1.1") + b"\n" + make_access_line("1.2.3.4") + b"\n")
        state = tailer.run_pass()
        # Appended lines: 33.1.1.1 -> GB, 1.2.3.4 -> AU; earlier AU total persists.
        self.assertEqual(state["totals"], {"AU": 2, "GB": 1})

    def test_inode_change_preserves_totals_but_resets_offset(self):
        log_path = os.path.join(self.scratch, "access.log")
        with open(log_path, "wb") as fh:
            fh.write(make_access_line("8.8.8.8") + b"\n")
        tailer = ngx.LogTailer(self._fresh_db(), log_path, self._state_path())
        tailer.run_pass()
        # Simulate rotation: move the old file away and start a fresh one.
        rotated = os.path.join(self.scratch, "access.log.1")
        os.replace(log_path, rotated)
        with open(log_path, "wb") as fh:
            fh.write(make_access_line("33.1.1.1") + b"\n")
        state = tailer.run_pass()
        self.assertEqual(
            state["totals"], {"AU": 1, "GB": 1}, "cumulative series continue smoothly across rotation"
        )
        self.assertEqual(state["offset"], os.path.getsize(log_path))

    def test_partial_line_buffered_not_double_counted(self):
        log_path = os.path.join(self.scratch, "access.log")
        with open(log_path, "wb") as fh:
            fh.write(make_access_line("8.8.8.8") + b"\n" + b'{"remote_addr": "33.')
        tailer = ngx.LogTailer(self._fresh_db(), log_path, self._state_path())
        state = tailer.run_pass()
        self.assertEqual(state["totals"], {"AU": 1})
        # Complete the partial line; it must be counted exactly once.
        with open(log_path, "ab") as fh:
            fh.write(b'1.1.1", "status": 200}\n')
        state = tailer.run_pass()
        self.assertEqual(state["totals"], {"AU": 1, "GB": 1})

    def test_malformed_lines_skipped_never_fatal(self):
        log_path = os.path.join(self.scratch, "access.log")
        garbage = [
            b"this is not json",
            b"{}",
            b'{"remote_addr": 42}',
            b'{"remote_addr": "8.8.8.8"}',  # valid, only remote_addr required
            b'{"server_name": "x"}\n\xff\xfe binary junk',
        ]
        with open(log_path, "wb") as fh:
            fh.write(b"".join(line + b"\n" for line in garbage))
        tailer = ngx.LogTailer(self._fresh_db(), log_path, self._state_path())
        state = tailer.run_pass()
        self.assertEqual(state["totals"], {"AU": 1})

    def test_missing_log_file_is_not_fatal(self):
        tailer = ngx.LogTailer(self._fresh_db(), os.path.join(self.scratch, "absent.log"), self._state_path())
        state = tailer.run_pass()
        self.assertEqual(state["totals"], {})

    def test_internal_ranges_excluded_verbatim_regex(self):
        internals = [
            "10.1.2.3",
            "127.0.0.1",
            "169.254.10.10",
            "100.64.0.1",
            "100.127.255.254",
            "172.16.0.1",
            "172.31.255.255",
            "192.168.1.1",
            "::1",
            "fc00::1",
            "fd7f:1::",
            "fe80::1",
        ]
        for ip in internals:
            with self.subTest(ip=ip):
                self.assertIsNotNone(ngx.INTERNAL_IP_RE.match(ip))
        externals_probe = ["8.8.8.8", "33.1.1.1", "172.15.0.1", "172.32.0.1", "11.0.0.1"]
        for ip in externals_probe:
            with self.subTest(ip=ip):
                self.assertIsNone(ngx.INTERNAL_IP_RE.match(ip))

    def test_state_survives_restart_from_disk(self):
        log_path = os.path.join(self.scratch, "access.log")
        with open(log_path, "wb") as fh:
            fh.write(make_access_line("8.8.8.8") + b"\n")
        first = ngx.LogTailer(self._fresh_db(), log_path, self._state_path())
        first.run_pass()
        with open(log_path, "ab") as fh:
            fh.write(make_access_line("33.1.1.1") + b"\n")
        # Brand-new tailer instance must pick up persisted totals.
        second = ngx.LogTailer(self._fresh_db(), log_path, self._state_path())
        state = second.run_pass()
        self.assertEqual(state["totals"], {"AU": 1, "GB": 1})
        with open(self._state_path(), "r", encoding="utf-8") as fh:
            on_disk = json.load(fh)
        self.assertEqual(on_disk["totals"], {"AU": 1, "GB": 1})
        self.assertIn("inode", on_disk)


# ---------------------------------------------------------------------------
# Task 5: HTTP exposition
# ---------------------------------------------------------------------------


class TestRenderMetrics(unittest.TestCase):
    def test_help_and_type_lines_present_and_first(self):
        body = ngx.render_metrics({"AU": 3, "GB": 1})
        lines = body.splitlines()
        self.assertTrue(lines[0].startswith("# HELP nginx_geo_external_requests_total "))
        self.assertEqual(lines[1], "# TYPE nginx_geo_external_requests_total counter")
        self.assertNotIn("\n", lines[0])

    def test_one_line_per_country_sorted_deterministically(self):
        body = ngx.render_metrics({"GB": 5, "AU": 2, "DE": 1})
        data_lines = [ln for ln in body.splitlines() if not ln.startswith("#")]
        self.assertEqual(len(data_lines), 3)
        parsed = []
        for ln in data_lines:
            m = re.match(
                r'^nginx_geo_external_requests_total\{country_iso="([^"]*)",geohash="([^"]*)"\} (\d+)$',
                ln,
            )
            self.assertIsNotNone(m, ln)
            parsed.append((m.group(1), m.group(2), int(m.group(3))))
        self.assertEqual(parsed, sorted(parsed))

    def test_values_integral_and_labels_complete(self):
        body = ngx.render_metrics({"AU": 7})
        m = re.search(r'^nginx_geo_external_requests_total\{country_iso="([^"]+)",geohash="([^"]+)"\} (\d+)$', body, re.M)
        self.assertIsNotNone(m, body)
        iso, geohash, value = m.groups()
        self.assertEqual(iso, "AU")
        self.assertEqual(len(geohash), 5)
        self.assertEqual(int(value), 7)
        self.assertIn(iso, ngx.COUNTRY_CENTROIDS)

    def test_label_escaping(self):
        # Adversarial label values must survive the exposition encoding:
        # backslash, double quote and newline are escaped per Prometheus text
        # format conventions.
        nasty_key = 'A"B\\C\nD'
        body = ngx.render_metrics({nasty_key: 1})
        data_lines = [ln for ln in body.splitlines() if ln and not ln.startswith("#")]
        self.assertEqual(len(data_lines), 1)
        m = re.match(
            r'^nginx_geo_external_requests_total\{country_iso="((?:[^"\\]|\\.)*)",geohash="((?:[^"\\]|\\.)*)"\} 1$',
            data_lines[0],
        )
        self.assertIsNotNone(m, data_lines[0])
        iso_field, _ = m.groups()
        self.assertIn(r"\"", iso_field)
        self.assertIn("\\n", iso_field)
        self.assertIn("\\\\", iso_field)
        # Inverse-unescaping the captured field must reproduce the original key.
        recovered = re.sub(
            r"\\(.)",
            lambda mo: {"n": "\n", '"': '"', "\\": "\\"}.get(mo.group(1), mo.group(0)),
            iso_field,
        )
        self.assertEqual(recovered, nasty_key)

    def test_empty_totals_emit_headers_only(self):
        body = ngx.render_metrics({})
        self.assertTrue(body.startswith("# HELP nginx_geo_external_requests_total "))
        self.assertFalse(any(ln and not ln.startswith("#") for ln in body.splitlines()))


class TestServerEndToEnd(ScratchTestCase):
    def test_metrics_endpoint_parses_as_prometheus_text(self):
        totals = {"AU": 2, "GB": 1, "DE": 9}
        store = {"totals": dict(totals), "lock": threading.Lock()}
        srv = ngx.start_server(store, port=0)
        self.addCleanup(srv.server_close)
        self.addCleanup(srv.shutdown)
        worker = threading.Thread(target=srv.serve_forever, daemon=True)
        worker.start()
        self.addCleanup(worker.join, 5)
        port = srv.server_address[1]
        with urllib.request.urlopen(f"http://127.0.0.1:{port}/metrics", timeout=5) as resp:
            self.assertEqual(resp.status, 200)
            ctype = resp.headers.get("Content-Type", "")
            self.assertIn("text/plain", ctype)
            body = resp.read().decode("utf-8")
        self.assertIn("# HELP nginx_geo_external_requests_total ", body)
        self.assertIn('# TYPE nginx_geo_external_requests_total counter', body)
        for iso, count in totals.items():
            pat = rf'nginx_geo_external_requests_total\{{country_iso="{iso}",geohash="[0-9abcdefghjkmnpqrstuvwxyz]{{5}}"}} {count}\b'
            self.assertRegex(body, pat)
        self.assertNotIn("\x00", body)

    def test_unknown_path_returns_404(self):
        srv = ngx.start_server({"totals": {}, "lock": threading.Lock()}, port=0)
        self.addCleanup(srv.server_close)
        self.addCleanup(srv.shutdown)
        worker = threading.Thread(target=srv.serve_forever, daemon=True)
        worker.start()
        self.addCleanup(worker.join, 5)
        port = srv.server_address[1]
        try:
            urllib.request.urlopen(f"http://127.0.0.1:{port}/nope", timeout=5)
        except urllib.error.HTTPError as err:
            self.assertEqual(err.code, 404)
            err.close()
        else:
            self.fail("expected HTTP 404 for unknown path")


if __name__ == "__main__":
    unittest.main(verbosity=2)
