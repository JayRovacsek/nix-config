#!/usr/bin/env python3
"""nginx-geo counter daemon — external-request origin counting for the Grafana geomap.

Tails the local nginx JSON access log (``/var/log/nginx/access.log``), classifies
external client IPs with the same internal-scope regex the nginx dashboard's
external panels use, resolves them against the MaxMind GeoLite **legacy**
``GeoIP.dat`` trie (IPv4 only — see limitations below), and exposes cumulative
Prometheus counters labelled with ISO country code plus a precision-5 geohash
of the country reference centroid. Stdlib only; Python 3.11+ compatible; no
third-party imports, no outbound runtime calls.

Locked metric contract (see docs/superpowers/plans/2026-12-20-nginx-geo-geomap.md):
  * metric ``nginx_geo_external_requests_total`` — COUNTER, monotonically
    increasing since service start (includes first-run replay of the current
    log file); state survives restarts via ``StateDirectory`` persistence.
  * labels ``country_iso`` (ISO 3166-1 alpha-2 uppercase) and ``geohash``
    (precision-5 base32 of the country centroid). The ``host`` label is injected
    by Alloy's static-config labels, not emitted here.
  * resolution misses are dropped entirely (never inflating a real country)
    and only noted on the debug log.

-------------------------------------------------------------------------------
Legacy ``.dat`` binary format specification (Task 1 research outcome)
-------------------------------------------------------------------------------
Sources consulted (fetched 2026-12-20 from the Internet Archive mirror of
MaxMind's legacy distribution; the authoritative C implementation):

  * ``libGeoIP`` 1.5.1 — ``GeoIP.c`` / ``GeoIP.h``, retrieved via
    https://web.archive.org/web/20150907211817if_/http://geolite.maxmind.com/
    download/geoip/api/c/GeoIP-1.5.1.tar.gz (GPL-compatible LGPL 2.1 source;
    format facts only — this file is an independent Python implementation).
  * Empirical cross-check against the exact database this repo ships
    (``pkgs.geolite-legacy`` → ``share/GeoIP/GeoIP.dat``; nixpkgs snapshots the
    Arch ``geoip-database`` package, mailfud.org/geoip-legacy redistribution,
    snapshot 20260204) — see the smoke tests in test_nginx_geo_counter.py.

Layout facts relied upon (constant names/values from libGeoIP 1.5.1):

  * Little-endian throughout. The IPv4 country database is a **dense array of
    6-byte nodes**: node *i* occupies bytes ``[6i, 6i+6)`` holding two 24-bit
    little-endian child references — ``bytes[6i:6i+3]`` for the 0-branch,
    ``bytes[6i+3:6i+6]`` for the 1-branch (``_GeoIP_seek_record_gl`` in
    ``GeoIP.c`` reads ``record_length * 2`` bytes per step with
    ``record_length = STANDARD_RECORD_LENGTH = 3``).
  * The tree is walked MSB-first over the 32 address bits (``for depth = 31
    down to 0``). A child reference ``x`` with ``x >= COUNTRY_BEGIN``
    (``#define COUNTRY_BEGIN 16776960`` in ``GeoIP.c``) is a **leaf**;
    otherwise it is the byte-array index of the next node (the descent sets
    ``offset = x``).
  * Leaf decoding (``GeoIP_id_by_addr_gl``): ``country_id = x -
    COUNTRY_BEGIN``; the two-letter code comes from the static 255-entry
    ``GeoIP_country_code[255][3]`` table compiled into libGeoIP
    (``GeoIP.c`` lines 88–113), reproduced verbatim below as
    ``LIBGEOIP_COUNTRY_CODES``. Ids ``<= 0`` and the pseudo-codes ``--``,
    ``AP``, ``EU``, ``A1``, ``A2``, ``O1`` are treated as misses.
  * File trailer / edition detection (``_setup_segments``): the database type
    byte sits immediately after the last ``FF FF FF`` triplet; libGeoIP scans
    backwards from ``end-3`` in windows shifting one byte left per iteration
    (up to ``STRUCTURE_INFO_MAX_SIZE = 20`` tries). Reproduced faithfully by
    ``_detect_database_type``. ``GEOIP_COUNTRY_EDITION = 1`` (``GeoIP.h``);
    type bytes ``>= 106`` are pre-April-2003 encodings reduced by 105.
    Recent databases embed a descriptive string (e.g. ``GeoLite2 Country
    YYYYMMDD``) before the final ``FF FF FF 01``; the backward scan copes
    with it because the triplet lies within the 20-window reach.
  * There is **no leading file header** to parse for the country edition: the
    root node begins at byte offset 0. Corruption guards: reads beyond EOF,
    out-of-range node indices, absence of the trailer, or exhaustion of the
    32-bit walk all raise ``ValueError``.

Documented limitations:
  * IPv4 only — the legacy ``GeoIPv6.dat`` is not consumed; IPv6 external
    addresses therefore resolve to ``None`` and are dropped.
  * Allocation vintage is inherently stale (frozen ~2017-era assignments in
    the redistribution lineage); country granularity only.
"""

from __future__ import annotations

import argparse
import ipaddress
import json
import logging
import os
import re
import signal
import sys
import threading
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

LOG = logging.getLogger("nginx-geo")

METRIC_NAME = "nginx_geo_external_requests_total"
DEFAULT_PORT = 9119
DEFAULT_LOG_PATH = "/var/log/nginx/access.log"
DEFAULT_RESCAN_INTERVAL_SECONDS = 30.0
GEOHASH_PRECISION = 5

# --- Legacy .dat format constants (names and values from libGeoIP 1.5.1) ------
COUNTRY_BEGIN = 16776960  # #define COUNTRY_BEGIN, GeoIP.c
STANDARD_RECORD_LENGTH = 3  # #define STANDARD_RECORD_LENGTH, GeoIP.h
STRUCTURE_INFO_MAX_SIZE = 20  # #define STRUCTURE_INFO_MAX_SIZE, GeoIP.c
COUNTRY_EDITION_TYPE = 1  # GEOIP_COUNTRY_EDITION, GeoIP.h enum
LEGACY_TYPE_BIAS = 105  # "backwards compatibility" reduction, _setup_segments
NODE_BYTES = STANDARD_RECORD_LENGTH * 2

# --- Internal-scope exclusion regex -------------------------------------------
# Ported BYTE-FOR-BYTE from the dashboard's external-panel filter
# (modules/grafana/dashboards/nginx.json, `remote_addr !~` predicate; Go RE2
# and Python re agree on this syntax): RFC1918, loopback, link-local,
# CGNAT 100.64/10, IPv6 ::1, fc00::/7 and fe80::/10.
INTERNAL_IP_RE = re.compile(
    r"^(?:10[.].*"
    r"|127[.].*"
    r"|169[.]254[.].*"
    r"|100[.](?:6[4-9]|[7-9][0-9]|1[01][0-9]|12[0-7])[.].*"
    r"|172[.](?:1[6-9]|2[0-9]|3[01])[.].*"
    r"|192[.]168[.].*"
    r"|::1.*"
    r"|[fF][cCdD][0-9a-fA-F]{2}:.*"
    r"|[fF][eE][89aAbB][0-9a-fA-F]*:.*)"
)

# --- Frozen libGeoIP country-code table ----------------------------------------
# Verbatim transcription of GeoIP_country_code[255][3] from libGeoIP 1.5.1
# GeoIP.c lines 88-113 (see module docstring for the source provenance).
LIBGEOIP_COUNTRY_CODES = [
    "--", "AP", "EU", "AD", "AE", "AF", "AG", "AI", "AL", "AM", "CW",
    "AO", "AQ", "AR", "AS", "AT", "AU", "AW", "AZ", "BA", "BB",
    "BD", "BE", "BF", "BG", "BH", "BI", "BJ", "BM", "BN", "BO",
    "BR", "BS", "BT", "BV", "BW", "BY", "BZ", "CA", "CC", "CD",
    "CF", "CG", "CH", "CI", "CK", "CL", "CM", "CN", "CO", "CR",
    "CU", "CV", "CX", "CY", "CZ", "DE", "DJ", "DK", "DM", "DO",
    "DZ", "EC", "EE", "EG", "EH", "ER", "ES", "ET", "FI", "FJ",
    "FK", "FM", "FO", "FR", "SX", "GA", "GB", "GD", "GE", "GF",
    "GH", "GI", "GL", "GM", "GN", "GP", "GQ", "GR", "GS", "GT",
    "GU", "GW", "GY", "HK", "HM", "HN", "HR", "HT", "HU", "ID",
    "IE", "IL", "IN", "IO", "IQ", "IR", "IS", "IT", "JM", "JO",
    "JP", "KE", "KG", "KH", "KI", "KM", "KN", "KP", "KR", "KW",
    "KY", "KZ", "LA", "LB", "LC", "LI", "LK", "LR", "LS", "LT",
    "LU", "LV", "LY", "MA", "MC", "MD", "MG", "MH", "MK", "ML",
    "MM", "MN", "MO", "MP", "MQ", "MR", "MS", "MT", "MU", "MV",
    "MW", "MX", "MY", "MZ", "NA", "NC", "NE", "NF", "NG", "NI",
    "NL", "NO", "NP", "NR", "NU", "NZ", "OM", "PA", "PE", "PF",
    "PG", "PH", "PK", "PL", "PM", "PN", "PR", "PS", "PT", "PW",
    "PY", "QA", "RE", "RO", "RU", "RW", "SA", "SB", "SC", "SD",
    "SE", "SG", "SH", "SI", "SJ", "SK", "SL", "SM", "SN", "SO",
    "SR", "ST", "SV", "SY", "SZ", "TC", "TD", "TF", "TG", "TH",
    "TJ", "TK", "TM", "TN", "TO", "TL", "TR", "TT", "TV", "TW",
    "TZ", "UA", "UG", "UM", "US", "UY", "UZ", "VA", "VC", "VE",
    "VG", "VI", "VN", "VU", "WF", "WS", "YE", "YT", "RS", "ZA",
    "ZM", "ME", "ZW", "A1", "A2", "O1", "AX", "GG", "IM", "JE",
    "BL", "MF", "BQ", "SS",
]
assert len(LIBGEOIP_COUNTRY_CODES) == 255

# Pseudo-codes that are not ISO 3166-1 country origins; treated as misses.
NON_COUNTED_CODES = frozenset({"--", "AP", "EU", "A1", "A2", "O1"})

# --- Country reference centroids (ISO alpha-2 -> (latitude, longitude)) --------
# Approximate geographic centroids (~1 degree granularity), sufficient for a
# country-granularity heat layer at geohash precision 5 (~4.9 km cells); the
# panel aggregates by (country_iso, geohash), so cell wobble is invisible.
COUNTRY_CENTROIDS = {
    "AD": (42.51, 1.52), "AE": (24.45, 54.38), "AF": (33.94, 67.71),
    "AG": (17.06, -61.80), "AI": (18.22, -63.07), "AL": (41.15, 20.17),
    "AM": (40.07, 45.04), "AO": (-12.29, 17.57), "AQ": (-75.25, 0.00),
    "AR": (-34.00, -64.00), "AS": (-14.28, -170.13), "AT": (47.52, 14.55),
    "AU": (-25.27, 133.78), "AW": (12.52, -69.97), "AX": (60.19, 19.92),
    "AZ": (40.39, 47.79), "BA": (43.92, 17.67), "BB": (13.19, -59.54),
    "BD": (23.68, 90.36), "BE": (50.64, 4.67), "BF": (12.24, -1.56),
    "BG": (42.73, 25.49), "BH": (26.03, 50.55), "BI": (-3.37, 29.92),
    "BJ": (9.31, 2.32), "BL": (17.90, -62.83), "BM": (32.31, -64.75),
    "BN": (4.54, 114.73), "BO": (-16.71, -64.67), "BQ": (12.20, -68.26),
    "BR": (-10.33, -53.20), "BS": (24.25, -76.00), "BT": (27.51, 90.43),
    "BV": (-54.42, 3.41), "BW": (-22.19, 23.82), "BY": (53.53, 28.03),
    "BZ": (17.19, -88.76), "CA": (56.13, -106.35), "CC": (-12.16, 96.87),
    "CD": (-2.88, 23.66), "CF": (6.61, 20.94), "CG": (-0.80, 11.61),
    "CH": (46.82, 8.23), "CI": (7.54, -5.55), "CK": (-21.24, -159.76),
    "CL": (-31.76, -71.31), "CM": (5.68, 12.77), "CN": (35.03, 103.95),
    "CO": (3.92, -73.08), "CR": (9.75, -83.75), "CU": (21.52, -77.78),
    "CV": (15.10, -23.60), "CW": (12.14, -68.96), "CX": (-10.49, 105.69),
    "CY": (35.08, 33.17), "CZ": (49.82, 15.47), "DE": (51.17, 10.45),
    "DJ": (11.83, 42.59), "DK": (56.26, 9.50), "DM": (15.41, -61.37),
    "DO": (18.74, -70.16), "DZ": (28.03, 1.66), "EC": (-1.33, -79.37),
    "EE": (58.60, 25.26), "EG": (26.59, 30.03), "EH": (24.22, -12.85),
    "ER": (15.18, 39.78), "ES": (40.31, -3.65), "ET": (9.15, 40.49),
    "FI": (63.25, 25.92), "FJ": (-17.26, 178.29), "FK": (-51.73, -59.42),
    "FM": (7.35, 150.95), "FO": (61.95, -6.63), "FR": (46.60, 2.15),
    "GA": (-0.58, 11.71), "GB": (53.73, -1.50), "GD": (12.12, -61.67),
    "GE": (42.32, 43.36), "GF": (3.93, -53.13), "GG": (49.45, -2.59),
    "GH": (7.95, -1.02), "GI": (36.14, -5.35), "GL": (71.00, -40.00),
    "GM": (13.44, -15.31), "GN": (9.95, -9.70), "GP": (16.17, -61.60),
    "GQ": (1.65, 10.27), "GR": (39.07, 21.82), "GS": (-54.42, -36.38),
    "GT": (15.50, -90.23), "GU": (13.44, 144.79), "GW": (11.80, -15.18),
    "GY": (4.86, -58.93), "HK": (22.32, 114.17), "HM": (-53.11, 73.45),
    "HN": (15.20, -86.24), "HR": (45.10, 15.20), "HT": (18.97, -72.29),
    "HU": (47.16, 19.50), "ID": (-2.48, 117.89), "IE": (53.41, -8.24),
    "IL": (31.05, 34.85), "IM": (54.24, -4.55), "IN": (21.00, 78.00),
    "IO": (-7.33, 72.42), "IQ": (33.22, 43.68), "IR": (32.65, 53.69),
    "IS": (64.96, -19.02), "IT": (42.50, 12.50), "JE": (49.21, -2.13),
    "JM": (18.11, -77.30), "JO": (31.24, 36.51), "JP": (36.20, 138.25),
    "KE": (0.42, 37.91), "KG": (41.45, 74.65), "KH": (12.57, 104.86),
    "KI": (1.50, 173.00), "KM": (-11.65, 43.33), "KN": (17.36, -62.78),
    "KP": (40.10, 127.19), "KR": (36.31, 127.83), "KW": (29.34, 47.49),
    "KY": (19.32, -81.25), "KZ": (48.10, 66.99), "LA": (19.86, 102.50),
    "LB": (33.92, 35.85), "LC": (13.91, -60.98), "LI": (47.17, 9.55),
    "LK": (7.87, 80.77), "LR": (6.45, -9.43), "LS": (-29.61, 28.23),
    "LT": (55.36, 23.95), "LU": (49.77, 6.08), "LV": (56.85, 24.63),
    "LY": (27.00, 17.00), "MA": (31.90, -6.90), "MC": (43.74, 7.42),
    "MD": (47.19, 28.49), "ME": (42.71, 19.24), "MF": (18.09, -63.95),
    "MG": (-19.39, 46.92), "MH": (7.10, 171.19), "MK": (41.60, 21.70),
    "ML": (17.35, -3.20), "MM": (21.91, 95.96), "MN": (46.82, 103.85),
    "MO": (22.19, 113.54), "MP": (15.20, 145.75), "MQ": (14.64, -61.00),
    "MR": (20.26, -9.20), "MS": (16.74, -62.19), "MT": (35.94, 14.44),
    "MU": (-20.29, 57.58), "MV": (3.20, 73.22), "MW": (-13.25, 34.30),
    "MX": (23.95, -102.55), "MY": (4.15, 102.05), "MZ": (-18.67, 35.53),
    "NA": (-22.13, 17.17), "NC": (-21.40, 165.60), "NE": (17.61, 8.08),
    "NF": (-29.04, 167.95), "NG": (9.08, 8.68), "NI": (12.87, -85.03),
    "NL": (52.20, 5.35), "NO": (61.00, 8.80), "NP": (28.17, 84.09),
    "NR": (-0.53, 166.93), "NU": (-19.05, -169.87), "NZ": (-41.80, 172.80),
    "OM": (21.00, 57.00), "PA": (8.54, -80.10), "PE": (-9.19, -75.02),
    "PF": (-17.65, -149.43), "PG": (-6.56, 144.53), "PH": (12.88, 121.77),
    "PK": (30.38, 69.35), "PL": (52.10, 19.40), "PM": (46.90, -56.30),
    "PN": (-25.07, -130.10), "PR": (18.22, -66.40), "PS": (31.90, 35.20),
    "PT": (39.60, -8.00), "PW": (7.50, 134.60), "PY": (-23.35, -58.40),
    "QA": (25.29, 51.53), "RE": (-21.12, 55.54), "RO": (45.90, 24.97),
    "RS": (44.02, 21.01), "RU": (61.50, 100.00), "RW": (-1.99, 29.87),
    "SA": (24.32, 44.65), "SB": (-9.61, 160.43), "SC": (-4.62, 55.46),
    "SD": (15.67, 30.22), "SE": (62.00, 15.00), "SG": (1.36, 103.82),
    "SH": (-15.95, -5.72), "SI": (46.12, 14.82), "SJ": (78.00, 16.00),
    "SK": (48.72, 19.45), "SL": (8.48, -11.76), "SM": (43.77, 12.42),
    "SN": (14.40, -14.40), "SO": (5.15, 46.20), "SR": (3.92, -56.03),
    "SS": (7.85, 30.20), "ST": (0.18, 6.61), "SV": (13.82, -88.91),
    "SX": (18.02, -63.05), "SY": (34.85, 39.00), "SZ": (-26.55, 31.47),
    "TC": (21.75, -71.80), "TD": (15.45, 18.73), "TF": (-49.35, 70.22),
    "TG": (8.62, 0.82), "TH": (15.10, 101.00), "TJ": (38.90, 71.20),
    "TK": (-9.20, -171.20), "TM": (39.20, 59.40), "TN": (34.10, 9.60),
    "TO": (-19.20, -175.15), "TL": (-8.83, 125.91), "TR": (39.00, 35.30),
    "TT": (10.45, -61.30), "TV": (-8.52, 179.22), "TW": (23.75, 120.97),
    "TZ": (-6.37, 34.89), "UA": (48.90, 31.30), "UG": (1.37, 32.29),
    "UM": (19.28, 166.64), "US": (39.83, -98.58), "UY": (-32.80, -56.00),
    "UZ": (41.75, 63.55), "VA": (41.90, 12.45), "VC": (12.98, -61.29),
    "VE": (7.10, -66.10), "VG": (18.42, -64.62), "VI": (18.34, -64.91),
    "VN": (16.60, 106.50), "VU": (-15.37, 166.95), "WF": (-13.28, -176.18),
    "WS": (-13.76, -172.10), "YE": (15.90, 47.50), "YT": (-12.82, 45.15),
    "ZA": (-29.00, 25.10), "ZM": (-13.10, 27.85), "ZW": (-19.02, 29.85),
}

LOG.addHandler(logging.NullHandler())


# ---------------------------------------------------------------------------
# Task 2: legacy .dat trie reader
# ---------------------------------------------------------------------------


def _read_le24(data: bytes, offset: int) -> int:
    """Little-endian 24-bit read, exactly as libGeoIP's unrolled decoder."""
    return data[offset] | (data[offset + 1] << 8) | (data[offset + 2] << 16)


class GeoIpDatabase:
    """Read-only resolver for the MaxMind legacy IPv4 country ``.dat``."""

    def __init__(self, path: str) -> None:
        with open(path, "rb") as fh:
            self._data = fh.read()
        if len(self._data) < NODE_BYTES:
            raise ValueError(f"{path}: file too small to be a legacy .dat")
        self._detect_database_type()

    def _detect_database_type(self) -> None:
        """Faithful port of libGeoIP's ``_setup_segments`` trailer scan.

        Starting three bytes from EOF, examine overlapping 3-byte windows
        shifting one byte left each iteration (at most STRUCTURE_INFO_MAX_SIZE
        iterations); on finding ``FF FF FF`` the following byte is the edition
        type (reduced by LEGACY_TYPE_BIAS when >= 106).
        """
        size = len(self._data)
        cursor = size - 3
        found_at = None
        for _ in range(STRUCTURE_INFO_MAX_SIZE):
            if cursor < 0:
                break
            if self._data[cursor : cursor + 3] == b"\xff\xff\xff":
                found_at = cursor
                break
            cursor -= 1
        if found_at is None:
            raise ValueError("legacy .dat: missing structure-info trailer (FF FF FF)")
        type_pos = found_at + 3
        if type_pos >= size:
            raise ValueError("legacy .dat: trailer present but edition byte missing")
        raw_type = self._data[type_pos]
        db_type = raw_type - LEGACY_TYPE_BIAS if raw_type >= 106 else raw_type
        if db_type != COUNTRY_EDITION_TYPE:
            raise ValueError(
                f"legacy .dat: unsupported database edition {db_type} "
                f"(expected {COUNTRY_EDITION_TYPE} = Country Edition)"
            )

    def resolve_country(self, address: str) -> str | None:
        """Return the ISO alpha-2 country for ``address``, or ``None`` on miss.

        ``None`` covers: internal-scope addresses, non-IPv4 addresses (the
        legacy dat carries no v6 data), malformed input, unmapped/placeholder
        table entries, and countries without a centroid entry. Callers must
        never attribute such misses to a real country.
        """
        if not isinstance(address, str) or not address:
            return None
        if INTERNAL_IP_RE.match(address):
            return None
        try:
            parsed = ipaddress.ip_address(address)
        except ValueError:
            LOG.debug("dropping malformed remote_addr=%r", address)
            return None
        if parsed.version != 4:
            # Documented limitation: legacy v6 databases are not consumed.
            return None

        ip_num = int(parsed)
        data = self._data
        offset = 0
        for depth in range(31, -1, -1):
            base = offset * NODE_BYTES
            if base + NODE_BYTES > len(data):
                raise ValueError(
                    f"legacy .dat: node offset {offset} exceeds file bounds "
                    "(truncated or corrupt)"
                )
            branch_bit = (ip_num >> depth) & 1
            x = _read_le24(data, base + (STANDARD_RECORD_LENGTH if branch_bit else 0))
            if x >= COUNTRY_BEGIN:
                country_id = x - COUNTRY_BEGIN
                if country_id <= 0 or country_id >= len(LIBGEOIP_COUNTRY_CODES):
                    LOG.debug("remote_addr=%s: leaf id %d out of table range", address, country_id)
                    return None
                code = LIBGEOIP_COUNTRY_CODES[country_id]
                if code in NON_COUNTED_CODES:
                    return None
                if code not in COUNTRY_CENTROIDS:
                    LOG.debug("remote_addr=%s: code %s has no centroid entry", address, code)
                    return None
                return code
            offset = x
        raise ValueError(
            "legacy .dat: 32-bit walk exhausted without a leaf (corrupt database)"
        )


# ---------------------------------------------------------------------------
# Task 3: geohash encoder / decoder (base32, interleaved bits)
# ---------------------------------------------------------------------------

BASE32_ALPHABET = "0123456789bcdefghjkmnpqrstuvwxyz"


def encode_geohash(latitude: float, longitude: float, precision: int = 5) -> str:
    """Encode a coordinate to a base32 geohash of ``precision`` characters.

    Longitude supplies the first (most-significant) bit; axes then alternate.
    Negative (southern/western) coordinates fall naturally out of the
    bounding-interval arithmetic.
    """
    if not 1 <= precision <= 20:
        raise ValueError("precision must be between 1 and 20")
    lat_lo, lat_hi = -90.0, 90.0
    lng_lo, lng_hi = -180.0, 180.0
    out_chars: list[str] = []
    bit = 0
    chunk = 0
    axis_is_longitude = True
    for _ in range(precision * 5):
        if axis_is_longitude:
            mid = (lng_lo + lng_hi) / 2.0
            if longitude >= mid:
                chunk = chunk * 2 + 1
                lng_lo = mid
            else:
                chunk = chunk * 2
                lng_hi = mid
        else:
            mid = (lat_lo + lat_hi) / 2.0
            if latitude >= mid:
                chunk = chunk * 2 + 1
                lat_lo = mid
            else:
                chunk = chunk * 2
                lat_hi = mid
        axis_is_longitude = not axis_is_longitude
        bit += 1
        if bit == 5:
            out_chars.append(BASE32_ALPHABET[chunk])
            bit = 0
            chunk = 0
    return "".join(out_chars)


def decode_geohash(geohash: str) -> tuple[float, float, float, float]:
    """Decode a geohash to its bounding box ``(lat_lo, lng_lo, lat_hi, lng_hi)``."""
    lat_lo, lat_hi = -90.0, 90.0
    lng_lo, lng_hi = -180.0, 180.0
    axis_is_longitude = True
    for char in geohash:
        try:
            value = BASE32_ALPHABET.index(char)
        except ValueError:
            raise ValueError(f"invalid geohash character {char!r}") from None
        for bit_position in (4, 3, 2, 1, 0):
            bit = (value >> bit_position) & 1
            if axis_is_longitude:
                mid = (lng_lo + lng_hi) / 2.0
                if bit:
                    lng_lo = mid
                else:
                    lng_hi = mid
            else:
                mid = (lat_lo + lat_hi) / 2.0
                if bit:
                    lat_lo = mid
                else:
                    lat_hi = mid
            axis_is_longitude = not axis_is_longitude
    return lat_lo, lng_lo, lat_hi, lng_hi


# ---------------------------------------------------------------------------
# Task 4: log tailer + state persistence
# ---------------------------------------------------------------------------

# state.json schema (written atomically via os.replace):
#   {
#     "version": 1,
#     "inode":  <int | null>,   # st_ino of the log file the offset refers to
#     "offset": <int>,          # bytes consumed in that file (resume point)
#     "totals": { "<ISO>": <int>, ... }  # cumulative per-country counters
#   }
STATE_SCHEMA_VERSION = 1


class LogTailer:
    """Consumes appended nginx JSON access-log lines into cumulative totals."""

    def __init__(self, database: GeoIpDatabase, log_path: str, state_path: str) -> None:
        self.database = database
        self.log_path = log_path
        self.state_path = state_path
        self.state = self._load_state()

    def _fresh_state(self) -> dict:
        return {"version": STATE_SCHEMA_VERSION, "inode": None, "offset": 0, "totals": {}}

    def _load_state(self) -> dict:
        try:
            with open(self.state_path, "r", encoding="utf-8") as fh:
                loaded = json.load(fh)
        except FileNotFoundError:
            return self._fresh_state()
        except (OSError, ValueError) as exc:
            LOG.warning("ignoring unreadable state file %s: %s", self.state_path, exc)
            return self._fresh_state()
        if not isinstance(loaded, dict) or not isinstance(loaded.get("totals"), dict):
            LOG.warning("state file %s malformed; starting fresh", self.state_path)
            return self._fresh_state()
        fresh = self._fresh_state()
        fresh["inode"] = loaded.get("inode")
        fresh["offset"] = int(loaded.get("offset") or 0)
        clean_totals: dict[str, int] = {}
        for key, value in loaded["totals"].items():
            try:
                clean_totals[str(key)] = int(value)
            except (TypeError, ValueError):
                LOG.warning("dropping malformed totals entry %r=%r", key, value)
        fresh["totals"] = clean_totals
        return fresh

    def _save_state(self) -> None:
        directory = os.path.dirname(self.state_path) or "."
        os.makedirs(directory, exist_ok=True)
        tmp_path = self.state_path + ".tmp"
        with open(tmp_path, "w", encoding="utf-8") as fh:
            json.dump(self.state, fh, sort_keys=True)
            fh.write("\n")
        os.replace(tmp_path, self.state_path)

    # Public alias so callers outside the class do not reach into privates.
    def flush_state(self) -> None:
        self._save_state()

    def run_pass(self) -> dict:
        """Replay any newly appended log bytes; persist and return the state."""
        totals = self.state["totals"]
        try:
            stat = os.stat(self.log_path)
        except OSError as exc:
            # Missing log (nginx not started yet) is not fatal; retry next pass.
            LOG.debug("log unavailable (%s); keeping previous offsets", exc)
            self._save_state()
            return self.state

        inode = stat.st_ino
        if inode != self.state["inode"]:
            # Rotation: the series continues smoothly, the offset restarts at
            # the head of the new file (totals intentionally preserved). Any
            # partial tail line buffered from the previous generation is
            # discarded here — a by-design worst case of one line of
            # under-count per rotation.
            self.state["offset"] = 0
        elif stat.st_size < self.state["offset"]:
            # Same-inode shrink (copytruncate-style rotation): the stored
            # offset now overshoots EOF, so restart from the head while the
            # totals contract stays intact.
            self.state["offset"] = 0
        self.state["inode"] = inode

        offset = int(self.state["offset"])
        try:
            with open(self.log_path, "rb") as fh:
                fh.seek(offset)
                chunk = fh.read()
        except OSError as exc:
            LOG.warning("cannot read %s: %s", self.log_path, exc)
            self._save_state()
            return self.state

        consumed_end = offset + len(chunk)
        if not chunk.endswith(b"\n"):
            # Rewind to the last complete line boundary; keep the trailing
            # partial line buffered for the next pass.
            newline_at = chunk.rfind(b"\n")
            complete = chunk[: newline_at + 1] if newline_at >= 0 else b""
            consumed_end = offset + len(complete)
        else:
            complete = chunk
        for raw_line in complete.split(b"\n"):
            if not raw_line.strip():
                continue
            try:
                entry = json.loads(raw_line.decode("utf-8", errors="replace"))
            except ValueError:
                LOG.debug("skipping malformed access-log line: %.120r", raw_line)
                continue
            if not isinstance(entry, dict):
                continue
            remote_addr = entry.get("remote_addr")
            if not isinstance(remote_addr, str):
                continue
            try:
                country = self.database.resolve_country(remote_addr)
            except ValueError as exc:
                # Isolate per-line resolve failures: a pathological record
                # (corrupt traversal input) is dropped like any miss and never
                # crash-loops the unit under Restart=always.
                LOG.warning(
                    "resolve failed for remote_addr=%r (%s); dropping record",
                    remote_addr,
                    exc,
                )
                continue
            if country is None:
                LOG.debug("dropped unresolvable remote_addr=%r", remote_addr)
                continue
            totals[country] = totals.get(country, 0) + 1
        self.state["offset"] = consumed_end
        self._save_state()
        return self.state


# ---------------------------------------------------------------------------
# Task 5: HTTP exposition (Prometheus text format, 127.0.0.1 only)
# ---------------------------------------------------------------------------


def _escape_label(value: str) -> str:
    """Escape a label value per the Prometheus text exposition conventions."""
    return value.replace("\\", "\\\\").replace('"', '\\"').replace("\n", "\\n")


def render_metrics(totals: dict[str, int]) -> str:
    """Render cumulative totals as Prometheus text exposition (sorted, deterministic)."""
    lines = [
        f"# HELP {METRIC_NAME} Cumulative external nginx requests per origin country since service start.",
        f"# TYPE {METRIC_NAME} counter",
    ]
    for iso in sorted(totals):
        centroid = COUNTRY_CENTROIDS.get(iso)
        geohash = encode_geohash(centroid[0], centroid[1], GEOHASH_PRECISION) if centroid else ""
        lines.append(
            f'{METRIC_NAME}{{country_iso="{_escape_label(iso)}",geohash="{geohash}"}} {int(totals[iso])}'
        )
    return "\n".join(lines) + "\n"


class _MetricsHandler(BaseHTTPRequestHandler):
    server_version = "nginx-geo/1.0"

    def log_message(self, fmt, *args):  # noqa: A002 - deliberate stdlib override
        # No per-request stderr spam; warnings only via the logger.
        LOG.debug("%s - " + fmt, self.address_string(), *args)

    def _respond(self, include_body: bool) -> None:
        totals_ref = self.server.metrics_store  # type: ignore[attr-defined]
        if self.path.rstrip("/") == "/metrics":
            with totals_ref["lock"]:
                body = render_metrics(dict(totals_ref["totals"])).encode("utf-8")
            self.send_response(200)
            self.send_header("Content-Type", "text/plain; version=0.0.4; charset=utf-8")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            if include_body:
                self.wfile.write(body)
        else:
            body = b"not found\n"
            self.send_response(404)
            self.send_header("Content-Type", "text/plain; charset=utf-8")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            if include_body:
                self.wfile.write(body)

    def do_GET(self):  # noqa: N802 - stdlib naming
        self._respond(include_body=True)

    def do_HEAD(self):  # noqa: N802 - stdlib naming
        self._respond(include_body=False)


def start_server(metrics_store: dict, port: int = DEFAULT_PORT) -> ThreadingHTTPServer:
    """Bind a ThreadingHTTPServer to 127.0.0.1 only (loopback confinement)."""
    server = ThreadingHTTPServer(("127.0.0.1", port), _MetricsHandler)
    server.daemon_threads = True
    server.metrics_store = metrics_store  # type: ignore[attr-defined]
    return server


# ---------------------------------------------------------------------------
# Daemon entry point
# ---------------------------------------------------------------------------


def parse_args(argv: list[str] | None = None) -> argparse.Namespace:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--db-path", required=True, help="legacy GeoIP.dat path")
    parser.add_argument("--log-path", default=DEFAULT_LOG_PATH, help="nginx JSON access log")
    parser.add_argument("--state-file", required=True, help="persistent state.json path")
    parser.add_argument("--port", type=int, default=DEFAULT_PORT, help="loopback exposition port")
    parser.add_argument(
        "--interval",
        type=float,
        default=DEFAULT_RESCAN_INTERVAL_SECONDS,
        help="seconds between log rescans",
    )
    parser.add_argument("--verbose", action="store_true", help="emit debug log lines")
    return parser.parse_args(argv)




def main(argv: list[str] | None = None) -> int:
    args = parse_args(argv)
    logging.basicConfig(
        level=logging.DEBUG if args.verbose else logging.INFO,
        format="nginx-geo %(levelname)s %(message)s",
        stream=sys.stderr,
    )

    database = GeoIpDatabase(args.db_path)  # fail fast on a corrupt database
    tailer = LogTailer(database, args.log_path, args.state_file)
    # Snapshot-copy on publication so concurrent readers never observe the
    # tailer mid-mutation of the same dict object.
    metrics_store = {"totals": dict(tailer.state["totals"]), "lock": threading.Lock()}

    stop_requested = threading.Event()

    def _request_stop(signum, _frame):
        LOG.info("received signal %d; shutting down", signum)
        stop_requested.set()

    for sig in (signal.SIGTERM, signal.SIGINT):
        signal.signal(sig, _request_stop)

    server = start_server(metrics_store, args.port)
    server_thread = threading.Thread(target=server.serve_forever, name="metrics-http", daemon=True)
    server_thread.start()
    LOG.info("serving %s on http://127.0.0.1:%d/metrics", METRIC_NAME, args.port)

    try:
        while not stop_requested.is_set():
            tailer.run_pass()
            # Publish the freshly reconciled totals to the exposition server.
            with metrics_store["lock"]:
                metrics_store["totals"] = dict(tailer.state["totals"])
            stop_requested.wait(timeout=args.interval)
    finally:
        server.shutdown()
        server_thread.join(timeout=5)
        tailer.flush_state()
    return 0


if __name__ == "__main__":
    sys.exit(main())
