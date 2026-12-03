"""Newick trees: reading, rooting on the outgroup, most recent common
ancestors and writing, for the programs that need a rooted tree (the dating
programs, mPTP, LSD2).

A small tree class is used instead of Biopython's so the support labels
(``95.2/100``), zero-length branches and polytomies stay as the programs
wrote them.
"""
from __future__ import annotations

import os
import re
from dataclasses import dataclass, field


@dataclass(eq=False)
class Node:
    name: str = ""
    length: float | None = None
    label: str | None = None
    children: list["Node"] = field(default_factory=list)
    parent: "Node | None" = field(default=None, repr=False)

    def add(self, child: "Node") -> "Node":
        child.parent = self
        self.children.append(child)
        return child

    @property
    def is_tip(self) -> bool:
        return not self.children

    def tips(self) -> list["Node"]:
        return [self] if self.is_tip else [t for c in self.children for t in c.tips()]

    def nodes(self) -> list["Node"]:
        return [self] + [n for c in self.children for n in c.nodes()]

    def tip_names(self) -> list[str]:
        return [t.name for t in self.tips()]


def parse_newick(text: str) -> Node:
    """Reads one Newick tree (quoted names, internal labels, lengths,
    ``[comments]`` dropped)."""
    s = re.sub(r"\[[^\]]*\]", "", text.strip())
    i = 0

    def name() -> str:
        nonlocal i
        if i < len(s) and s[i] == "'":
            j = i + 1
            out = []
            while j < len(s):
                if s[j] == "'" and j + 1 < len(s) and s[j + 1] == "'":
                    out.append("'")
                    j += 2
                elif s[j] == "'":
                    break
                else:
                    out.append(s[j])
                    j += 1
            i = j + 1
            return "".join(out)
        j = i
        while j < len(s) and s[j] not in "(),:;":
            j += 1
        out = s[i:j].strip()
        i = j
        return out

    def length() -> float | None:
        nonlocal i
        if i < len(s) and s[i] == ":":
            i += 1
            j = i
            while j < len(s) and s[j] not in "(),;":
                j += 1
            v = s[i:j].strip()
            i = j
            try:
                return float(v)
            except ValueError:
                return None
        return None

    def node() -> Node:
        nonlocal i
        n = Node()
        if i < len(s) and s[i] == "(":
            i += 1
            while True:
                n.add(node())
                if i < len(s) and s[i] == ",":
                    i += 1
                    continue
                break
            if i >= len(s) or s[i] != ")":
                raise ValueError(f"Newick: ')' expected at {i}")
            i += 1
            lab = name()
            n.label = lab or None
        else:
            n.name = name()
        n.length = length()
        return n

    root = node()
    return root


def _num(v: float) -> str:
    return "0" if v == 0 else f"{v:.10g}"


def to_newick(root: Node, *, lengths: bool = True, labels: bool = True) -> str:
    """Writes ``root`` as Newick."""
    def q(n: str) -> str:
        return f"'{n}'" if re.search(r"[\s(),:;\[\]']", n) else n

    def w(n: Node) -> str:
        out = q(n.name) if n.is_tip else "(" + ",".join(w(c) for c in n.children) + ")" + (n.label or "" if labels else "")
        if lengths and n.length is not None and n.parent is not None:
            out += ":" + _num(n.length)
        return out

    return w(root) + ";"


def read_tree(tree: str | os.PathLike | Node) -> Node:
    """A tree given as a :class:`Node`, a Newick string or a file with one."""
    if isinstance(tree, Node):
        return tree
    text = str(tree)
    if not text.lstrip().startswith("(") and os.path.isfile(text):
        with open(text, encoding="utf-8") as handle:
            text = handle.read()
    return parse_newick(text)


def copy_tree(n: Node) -> Node:
    c = Node(n.name, n.length, n.label)
    for k in n.children:
        c.add(copy_tree(k))
    return c


def mrca(root: Node, tips) -> Node | None:
    """Smallest node holding all ``tips`` (``None`` when one is missing)."""
    want = set(tips)
    names = set(root.tip_names())
    if not want or not want <= names:
        return None
    best = None
    for n in root.nodes():
        if n.is_tip and len(want) > 1:
            continue
        ts = set(n.tip_names())
        if want <= ts and (best is None or len(ts) < len(best.tip_names())):
            best = n
    return best


def _collapse_unary(root: Node) -> None:
    for n in list(root.nodes()):
        if len(n.children) == 1 and n.parent is not None:
            c, p = n.children[0], n.parent
            c.length = (c.length or 0) + (n.length or 0)
            c.label = c.label or n.label
            p.children[p.children.index(n)] = c
            c.parent = p


def reroot_above(root: Node, target: Node) -> Node:
    """Roots the tree on the branch above ``target`` (its length split in
    half); labels and lengths move with their branches."""
    if target is root:
        return root
    path = []
    n = target
    while n is not None:
        path.append(n)
        n = n.parent
    lengths = [path[j].length for j in range(len(path) - 1)]
    labels = [path[j].label for j in range(len(path) - 1)]
    for j in range(len(path) - 1):
        path[j + 1].children.remove(path[j])
    new = Node()
    half = (lengths[0] or 0) / 2
    target.length = half
    new.add(target)
    p1 = path[1]
    p1.length, p1.label = half, labels[0]
    new.add(p1)
    for j in range(1, len(path) - 1):
        child = path[j + 1]
        child.length, child.label = lengths[j], labels[j]
        path[j].add(child)
    _collapse_unary(new)
    new.parent = None
    return new


def root_on_outgroup(root: Node, outgroup) -> Node:
    """Roots on the smallest clade with every ``outgroup`` tip found."""
    names = set(outgroup) & set(root.tip_names())
    if not names:
        return root
    m = mrca(root, names)
    if m is root:
        ingroup = next((t for t in root.tips() if t.name not in names), root.tips()[0])
        root = reroot_above(root, ingroup)
        m = mrca(root, names)
        if m is None or m is root:
            return root
    return reroot_above(root, m)


def midpoint_root(root: Node) -> Node:
    """Roots halfway along the longest tip-to-tip path."""
    tips = root.tips()

    def dist_to_root(n: Node) -> float:
        d = 0.0
        while n.parent is not None:
            d += n.length or 0
            n = n.parent
        return d

    def ancestors(n: Node) -> list[Node]:
        out = []
        while n is not None:
            out.append(n)
            n = n.parent
        return out

    best = (0.0, tips[0], tips[0])
    depth = {id(t): dist_to_root(t) for t in tips}
    for i, a in enumerate(tips):
        anc = {id(x) for x in ancestors(a)}
        for b in tips[i + 1:]:
            lca = next(x for x in ancestors(b) if id(x) in anc)
            d = depth[id(a)] + depth[id(b)] - 2 * dist_to_root(lca)
            if d > best[0]:
                best = (d, a, b)
    d, a, b = best
    if d == 0:
        return root
    if depth[id(a)] < depth[id(b)]:
        a, b = b, a
    remaining = d / 2
    n = a
    while n.parent is not None and remaining > (n.length or 0):
        remaining -= n.length or 0
        n = n.parent
    new = reroot_above(root, n)
    # The midpoint is ``remaining`` above ``n`` rather than half of its branch.
    if len(new.children) == 2 and n in new.children:
        total = (new.children[0].length or 0) + (new.children[1].length or 0)
        n.length = remaining
        other = new.children[1] if new.children[0] is n else new.children[0]
        other.length = max(0.0, total - remaining)
    return new


def rooted_binary(tree, outgroup=()) -> Node:
    """The tree rooted on ``outgroup`` (or at the midpoint), with
    multifurcations resolved by zero-length branches and no labels: the
    form the dating programs and LSD2 need."""
    t = copy_tree(read_tree(tree))
    og = [o for o in outgroup if o in set(t.tip_names())]
    t = root_on_outgroup(t, og) if og else midpoint_root(t)
    for n in list(t.nodes()):
        n.label = None
        while len(n.children) > 2:
            a = n.children.pop()
            b = n.children.pop()
            join = Node(length=0.0)
            join.add(b)
            join.add(a)
            n.add(join)
    while len(t.children) == 1:
        t = t.children[0]
        t.parent = None
    return t


def root_to_tip(root: Node) -> float:
    """Mean distance from the root to the tips."""
    out = []

    def walk(n: Node, d: float) -> None:
        if n.is_tip:
            out.append(d)
        for c in n.children:
            walk(c, d + (c.length or 0))

    walk(root, 0.0)
    return sum(out) / len(out) if out else 0.0


def tree_height(root: Node) -> float:
    """Largest root-to-tip distance (the root age of a chronogram)."""
    best = 0.0

    def walk(n: Node, d: float) -> None:
        nonlocal best
        if n.is_tip:
            best = max(best, d)
        for c in n.children:
            walk(c, d + (c.length or 0))

    walk(root, 0.0)
    return best
