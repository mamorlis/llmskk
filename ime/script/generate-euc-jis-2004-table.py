#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 Mamoru Komachi
# SPDX-License-Identifier: GPL-3.0-or-later
"""
EUC-JIS-2004 から Unicode への変換表 (ime/macSKK/EucJis2004Table.swift) を作る。

元の表は Project X0213 の euc-jis-2004-std.txt (https://x0213.org/codetable/euc-jis-2004-std.txt)。
使い方:

    curl -O https://x0213.org/codetable/euc-jis-2004-std.txt
    python3 ime/script/generate-euc-jis-2004-table.py euc-jis-2004-std.txt > ime/macSKK/EucJis2004Table.swift

元の表と変えているのは次の 2 字だけで、GNU libiconv と glibc の EUC-JISX0213 に合わせている
(macOS 13 までの iconv は GNU libiconv で、macSKK はそれで EUC-JP の辞書を読んでいた)。

- 1-1-17 (0xA1B1) OVERLINE U+203E → FULLWIDTH MACRON U+FFE3
- 1-1-79 (0xA1EF) YEN SIGN U+00A5 → FULLWIDTH YEN SIGN U+FFE5
"""

import sys

# GNU libiconv と glibc に合わせて変える字
OVERRIDES = {
    0xA1B1: [0xFFE3],
    0xA1EF: [0xFFE5],
}

ROWS = 94
CELLS = 94


def read_table(path):
    table = {}
    with open(path, encoding="ascii") as f:
        for line in f:
            if line.startswith("#"):
                continue
            fields = line.rstrip("\n").split("\t")
            if len(fields) < 2 or not fields[1].startswith("U+"):
                continue
            code = int(fields[0], 16)
            table[code] = [int(value, 16) for value in fields[1][2:].split("+")]
    table.update(OVERRIDES)
    return table


def check_fixed_parts(table):
    """ASCII と半角カナは表と同じであることを確かめる (Swift 側では表を使わずに計算する)"""
    for code in range(0x80):
        assert table.get(code) == [code], hex(code)
    for code in range(0x8EA1, 0x8EE0):
        assert table.get(code) == [0xFF61 + code - 0x8EA1], hex(code)


def main():
    table = read_table(sys.argv[1])
    check_fixed_parts(table)
    lines = []
    count = 0
    for plane in (1, 2):
        for row in range(ROWS):
            cells = []
            for cell in range(CELLS):
                code = ((0xA1 + row) << 8) | (0xA1 + cell)
                if plane == 2:
                    code |= 0x8F0000
                values = table.get(code)
                if values is None:
                    cells.append("0")
                else:
                    assert len(values) <= 2 and all(0 < v <= 0x10FFFF for v in values), hex(code)
                    cells.append("+".join(f"{v:X}" for v in values))
                    count += 1
            lines.append("    " + " ".join(cells))
    print(f"""// SPDX-FileCopyrightText: 2026 Mamoru Komachi
// SPDX-License-Identifier: GPL-3.0-or-later
//
// このファイルは ime/script/generate-euc-jis-2004-table.py で作ったもので、手で直さない。
//
// 元の表は Project X0213 の euc-jis-2004-std.txt (https://x0213.org/codetable/euc-jis-2004-std.txt, 2009-05-03)。
// 元の表の著作権表示と使用条件:
//   Copyright (C) 2001 earthian@tama.or.jp, All Rights Reserved.
//   Copyright (C) 2001 I'O, All Rights Reserved.
//   Copyright (C) 2006, 2009 Project X0213, All Rights Reserved.
//   You can use, modify, distribute this table freely.

/// EUC-JIS-2004 (JIS X 0213:2004) の 2 バイトと 3 バイトの字の Unicode の値。字は {count} 個
enum EucJis2004Table {{
    /**
     * 1 行が 1 区で、1〜94 行目が第 1 面 (0xA1A1〜0xFEFE)、95〜188 行目が第 2 面 (0x8FA1A1〜0x8FFEFE)。
     * 行には 94 点ぶんの Unicode の値を 16 進で空白区切りに並べる。2 つの値で表す字 (か゚ など) は + でつなぐ。字のない点は 0
     */
    static let source = \"\"\"
{chr(10).join(lines)}
    \"\"\"
}}""")


if __name__ == "__main__":
    main()
