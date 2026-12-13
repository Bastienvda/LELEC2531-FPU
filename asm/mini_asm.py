#!/usr/bin/env python3
"""
Mini-assembleur pour le processeur ARM pipeline du Lab 5 (LELEC2531).

Il ne connait que ce que ce processeur execute vraiment :
  - ADD, SUB, AND, ORR (avec S et une condition), operande 2 = registre ou #imm8 (0..255)
  - LDR, STR  [Rn, #imm12]  (decalage positif de 0 a 4095)
  - B (avec condition)
Pas de CMP/MOV/LSL : ce processeur ne les implemente pas (CMP ecrirait dans R0).

Sert a verifier les .hex produits par AssDeb, et a generer ceux des simulations.

Utilisation : python3 mini_asm.py programme.s programme.hex
"""
import re
import sys

COND = {"EQ": 0x0, "NE": 0x1, "CS": 0x2, "HS": 0x2, "CC": 0x3, "LO": 0x3, "MI": 0x4,
        "PL": 0x5, "VS": 0x6, "VC": 0x7, "HI": 0x8, "LS": 0x9, "GE": 0xA, "LT": 0xB,
        "GT": 0xC, "LE": 0xD, "AL": 0xE, "": 0xE}
DP = {"AND": 0x0, "SUB": 0x2, "ADD": 0x4, "ORR": 0xC}


def reg(tok):
    tok = tok.strip().upper()
    if tok == "PC":
        return 15
    m = re.fullmatch(r"R(\d{1,2})", tok)
    if not m or int(m.group(1)) > 15:
        raise ValueError(f"registre invalide : {tok}")
    return int(m.group(1))


def imm(tok):
    tok = tok.strip()
    if not tok.startswith("#"):
        raise ValueError(f"immediat attendu : {tok}")
    return int(tok[1:], 0)


def split_mnemonic(word):
    """'SUBGT' -> ('SUB', 'GT', False) ; 'SUBS' -> ('SUB', '', True) ; 'BEQ' -> ('B', 'EQ', False)"""
    w = word.upper()
    for base in ("ADD", "SUB", "AND", "ORR", "LDR", "STR"):
        if w.startswith(base):
            rest = w[len(base):]
            s = False
            if base in DP and rest.endswith("S") and rest[:-1] in COND and rest != "LS" and rest != "HS" and rest != "VS" and rest != "MI" and rest != "CS":
                s, rest = True, rest[:-1]
            elif base in DP and rest == "S":
                s, rest = True, ""
            if rest not in COND:
                raise ValueError(f"condition inconnue : {word}")
            return base, rest, s
    if w.startswith("B") and w[1:] in COND:
        return "B", w[1:], False
    raise ValueError(f"instruction non supportee par ce processeur : {word}")


def parse(lines):
    """Retourne la liste (adresse, texte) et la table des etiquettes."""
    instrs, labels, addr = [], {}, 0
    for raw in lines:
        line = raw.split("@")[0].split("//")[0].strip()
        if not line:
            continue
        while True:  # etiquettes "nom:" ou "nom" seul sur la ligne
            m = re.match(r"^([A-Za-z_]\w*):\s*(.*)$", line)
            if not m:
                break
            labels[m.group(1)] = addr
            line = m.group(2).strip()
        if not line:
            continue
        if line.startswith("."):
            d = line.split()
            if d[0] == ".balign":
                n = int(d[1], 0)
                while addr % n:
                    instrs.append((addr, "NOP_PAD"))
                    addr += 4
            continue  # .text, .global, .end... ignores
        if re.fullmatch(r"[A-Za-z_]\w*", line) and split_ok(line) is False:
            labels[line] = addr  # etiquette sans ':' (style AssDeb)
            continue
        instrs.append((addr, line))
        addr += 4
    return instrs, labels


def split_ok(word):
    try:
        split_mnemonic(word)
        return True
    except ValueError:
        return False


def encode(addr, text, labels):
    if text == "NOP_PAD":
        return 0x00000000
    mnem, _, ops = text.partition(" ")
    base, cond, s = split_mnemonic(mnem)
    c = COND[cond] << 28
    if base == "B":
        target = labels[ops.strip()]
        off = (target - (addr + 8)) >> 2
        return c | (0b1010 << 24) | (off & 0xFFFFFF)
    if base in ("LDR", "STR"):
        m = re.fullmatch(r"\s*(\w+)\s*,\s*\[\s*(\w+)\s*(?:,\s*(#[-\w]+))?\s*\]\s*", ops)
        if not m:
            raise ValueError(f"syntaxe LDR/STR : {text}")
        rd, rn = reg(m.group(1)), reg(m.group(2))
        off = imm(m.group(3)) if m.group(3) else 0
        if not 0 <= off <= 0xFFF:
            raise ValueError(f"decalage hors limites (0..4095) : {text}")
        L = 1 if base == "LDR" else 0
        return c | (0x58 << 20) | (L << 20) | (rn << 16) | (rd << 12) | off
    # traitement de donnees : Rd, Rn, Op2
    parts = [p.strip() for p in ops.split(",")]
    if len(parts) != 3:
        raise ValueError(f"3 operandes attendus : {text}")
    rd, rn = reg(parts[0]), reg(parts[1])
    word = c | (DP[base] << 21) | (int(s) << 20) | (rn << 16) | (rd << 12)
    if parts[2].startswith("#"):
        v = imm(parts[2])
        if not 0 <= v <= 255:
            raise ValueError(f"immediat hors limites (0..255, pas de rotation) : {text}")
        return word | (1 << 25) | v
    return word | reg(parts[2])


def assemble(path_in, path_out):
    with open(path_in, encoding="utf-8") as f:
        instrs, labels = parse(f.readlines())
    words = [encode(a, t, labels) for a, t in instrs]
    if len(words) > 256:
        raise ValueError("programme trop long (256 mots max)")
    with open(path_out, "w", encoding="utf-8") as f:
        for w in words:
            f.write(f"{w:08X}\n")
    return words, labels


if __name__ == "__main__":
    words, labels = assemble(sys.argv[1], sys.argv[2])
    print(f"{len(words)} mots ecrits dans {sys.argv[2]}")
    for name, a in sorted(labels.items(), key=lambda kv: kv[1]):
        print(f"  {name:<14} 0x{a:03X}")
