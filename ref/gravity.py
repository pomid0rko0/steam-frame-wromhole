"""
Gravity through the wormhole (docs/gravity.md): the even solution f of (r^2 f')' = 2 f with SciPy's
DOP853, a reference for WormholeSpace's solver, and solve_2d, the full Laplace equation on an
(l, theta) grid without the separation, for ref/test_gravity.py.
"""
import numpy as np
from scipy.integrate import solve_ivp
from scipy.optimize import brentq


class Gravity:
    """f(l), f'(l) for the wormhole W (ref/wh.py), normalised so that f = r + beta / r^2 outside."""

    def __init__(self, W):
        self.W = W

        def rhs(l, y):
            r = float(W.r(np.array(l)))
            return [y[1] / r ** 2, 2.0 * y[0]]

        # p = r^2 f' (the flux) is continuous even across the crease of an h < R profile
        segs = [(0.0, W.Lc), (W.Lc, W.L)] if W.Lc > 0 else [(0.0, W.L)]
        y = [1.0, 0.0]
        self.sols = []
        for a, b in segs:
            s = solve_ivp(rhs, [a, b], y, method='DOP853', rtol=1e-13, atol=1e-15, dense_output=True)
            self.sols.append((a, b, s))
            y = s.y[:, -1]
        r = W.Rout
        f, fp = y[0], y[1] / r ** 2
        a = (2.0 * f + r * fp) / (3.0 * r)
        b = r * r * (f - r * fp) / 3.0
        self.scale = 1.0 / a
        self.beta = b / a

    def f(self, l):
        """(f, f') at l (arrays)."""
        l = np.asarray(l, dtype=float)
        al = np.abs(l)
        sg = np.where(l < 0, -1.0, 1.0)
        out_f = np.zeros_like(al)
        out_p = np.zeros_like(al)
        for a, b, s in self.sols:
            m = (al >= a) & (al <= b)
            if np.any(m):
                y = s.sol(al[m])
                out_f[m] = y[0] * self.scale
                out_p[m] = y[1] / self.W.r(al[m]) ** 2 * self.scale
        m = al > self.W.L
        r = al[m] - self.W.L + self.W.Rout
        out_f[m] = r + self.beta / r ** 2
        out_p[m] = 1.0 - 2.0 * self.beta / r ** 3
        return out_f, sg * out_p

    def side_g(self, l):
        """Strength of gravity at l on the throat's side (n_z = 0, the equator of its sphere), in g:
        f / r, along the sphere straight down."""
        f, _ = self.f(l)
        return f / self.W.r(np.asarray(l, dtype=float))

    def floor_level(self, l, lift):
        """Gravity on the floor at l, lift under the throat's centre, as the contours' coordinate (docs/gravity.md, «Показ»):
        10 g up to 1 g, then ten for each tenfold."""
        f, slope = self.f(l)
        c = (lift / self.W.r(l)) ** 2
        g = np.sqrt(slope ** 2 * c + (f / self.W.r(l)) ** 2 * (1 - c))
        return np.where(g < 1, 10 * g, 10 + 10 * np.log10(np.maximum(g, 1e-9)))

    def crossings(self, lift):
        """Where that crosses a contour's level: the |l| where it is 1 g, and where it is at any other whole level from 1 on."""
        W = self.W
        # out in a flat universe g^2 - 1 is beta / r^8 of a polynomial of r (docs/gravity.md, «Показ»), whatever beta is, and 1 g is where that is nought
        r = np.roots([2, 0, -6 * lift ** 2, self.beta, 0, 3 * self.beta * lift ** 2])
        r = r[(np.abs(r.imag) < 1e-9) & (r.real >= max(W.Rout, abs(lift)))].real
        one, others = list(W.L + r - W.Rout), []
        l = np.r_[np.linspace(0, W.L, 4001), W.L + np.geomspace(1e-3, 100, 2000)]
        l = l[W.r(l) >= abs(lift)]
        t = self.floor_level(l, lift)
        for n in range(1, int(t.max()) + 1):
            for i in np.flatnonzero((t[1:] < n) != (t[:-1] < n)):
                if n != 10 or l[i + 1] <= W.L:
                    (one if n == 10 else others).append(brentq(lambda x: self.floor_level(np.array([x]), lift)[0] - n, l[i], l[i + 1], xtol=1e-12))
        return np.sort(one), np.sort(others)


def solve_2d(W, lmax=60.0, dl=0.05, m=128):
    """Independent check: Laplace's equation in (l, theta) on a grid, no separation of variables.
    sin(th) d/dl (r^2 dphi/dl) + d/dth (sin(th) dphi/dth) = 0, phi = r cos(th) at l = +-lmax
    (the far field without its small r^-2 part). Returns l nodes, the cos(th) component of phi and
    the largest |phi - that component x cos(th)| (what separation leaves out)."""
    from scipy.sparse import coo_matrix
    from scipy.sparse.linalg import spsolve
    n = int(round(2 * lmax / dl))
    ls = np.linspace(-lmax, lmax, n + 1)
    dth = np.pi / m
    th = (np.arange(m) + 0.5) * dth
    s_face = np.sin(np.arange(m + 1) * dth)               # sin at the cell faces; 0 at the poles
    r_half = W.r(0.5 * (ls[1:] + ls[:-1])) ** 2              # r^2 between nodes
    inner = n - 1
    idx = lambda i, j: (i - 1) * m + j
    rows, cols, vals = [], [], []
    rhs = np.zeros(inner * m)
    for i in range(1, n):
        for j in range(m):
            k = idx(i, j)
            cw = np.sin(th[j]) * r_half[i - 1] / dl ** 2
            ce = np.sin(th[j]) * r_half[i] / dl ** 2
            cs = s_face[j] / dth ** 2
            cn = s_face[j + 1] / dth ** 2
            rows.append(k); cols.append(k); vals.append(-(cw + ce + cs + cn))
            for c, ii, jj in ((cw, i - 1, j), (ce, i + 1, j)):
                if ii == 0 or ii == n:
                    rhs[k] -= c * W.r(ls[ii]) * np.cos(th[jj])
                else:
                    rows.append(k); cols.append(idx(ii, jj)); vals.append(c)
            if j > 0:
                rows.append(k); cols.append(idx(i, j - 1)); vals.append(cs)
            if j < m - 1:
                rows.append(k); cols.append(idx(i, j + 1)); vals.append(cn)
    A = coo_matrix((vals, (rows, cols)), shape=(inner * m, inner * m)).tocsr()
    phi = spsolve(A, rhs).reshape(inner, m)
    wgt = np.cos(th) * np.sin(th)
    f = phi @ wgt / np.sum(np.cos(th) * wgt)                # cos(th) component
    rest = np.max(np.abs(phi - f[:, None] * np.cos(th)[None, :]))
    return ls[1:-1], f, rest
