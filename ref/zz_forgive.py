# forgive.py <seed:throat,...> <pairs>: what the rule of pair_checks (rays_near) says of images that are right, and of the same ones given to a ray a pixel off, or a way that is not theirs
import sys
sys.path.insert(0,'ref'); import in_flake  # noqa: first, into the flake's shell
import inspect,textwrap,math,collections,numpy as np
import app, moderngl, test_bodies as T
src=textwrap.dedent(inspect.getsource(T.pair_checks)); k=src.index("all_, lost = len(lost)"); ln=src.rindex('\n',0,k)+1; ind=' '*(k-ln)
add='''ok_ = np.flatnonzero(~np.isnan(want) & np.isfinite(want) & np.isfinite(got) & (got < 120))
for i_ in PICK.permutation(ok_)[:4]:
    def says(chi_, ac_, way_, p_):
        o_ = np.array([[1.0, 0.0, way_, 0.0], p_], float)
        return any(a_[0] is None for C_, E_, s_, c_ in (one, two) for _, _, a_ in rays_near(S, (en, ac_, not c_, C_, E_, s_, el, chi_), o_, way_ + 1.0))
    c_, a_, w_, p_ = float(chi[i_]), across[i_], float(got[i_]), both.point[i_].astype(float)
    n_ = np.cross(en, a_); t_ = 3 * APART / max(math.sin(c_), 1e-3)
    def spot(c): y_ = Way(S, el, c, w_ + 0.01).sol(np.array([w_])); return embed(S, y_[0], y_[2], en, a_)[0]
    along_ = np.linalg.norm(spot(c_ + 3 * APART if c_ < 1.57 else c_ - 3 * APART) - spot(c_)); round__ = abs(p_[:3] @ a_) * t_
    cls = lambda d: 'over 0.4 mm' if d > 4e-4 else 'under'
    for name_, v_ in (('0.6 of a pixel off along chi, a pixel being '+cls(along_), says(c_ + 1.8 * APART if c_ < 1.57 else c_ - 1.8 * APART, a_, w_, p_)), ('0.4 of a pixel off along chi, a pixel being '+cls(along_), says(c_ + 1.2 * APART if c_ < 1.57 else c_ - 1.2 * APART, a_, w_, p_)), ('0.25 of a pixel off along chi, a pixel being '+cls(along_), says(c_ + 0.75 * APART if c_ < 1.57 else c_ - 0.75 * APART, a_, w_, p_)), ('right', says(c_, a_, w_, p_)), ('a pixel off along chi, that is '+cls(along_), says(c_ + 3 * APART if c_ < 1.57 else c_ - 3 * APART, a_, w_, p_)), ('a pixel off round the eye, that is '+cls(round__), says(c_, math.cos(t_) * a_ + math.sin(t_) * n_, w_, p_)),
                      ('its way 1 % + 0.1 m shorter', says(c_, a_, 0.99 * w_ - 0.1 if w_ > 0.2 else w_ + 0.2, p_)), ('the point 5 mm aside', says(c_, a_, w_, p_ + 5e-3 * np.r_[n_, 0.0]))):
        TELL[name_, v_] += 1
'''
src=src[:ln]+textwrap.indent(add,ind)+src[ln:]; ns=vars(T); ns['TELL']=collections.Counter(); ns['PICK']=np.random.default_rng(5); exec(src,ns)
ctx=moderngl.create_standalone_context(backend='egl',require=430)
for q in sys.argv[1].split(','):
    seed,i=map(int,q.split(':')); r=np.random.default_rng(seed); sh=(T.SHAPES+[T.any_shape(r) for _ in range(T.ANY)])[i]; S=T.space(sh); P=T.Pixels(ctx,app.uploads([(sh[0],sh[1]+.5*sh[2],sh[1])])[0])
    w,n=ns['pair_checks'](S,P,np.random.default_rng([i,seed,2]),int(sys.argv[2])); print(q,len(w),'wrong of',n,flush=True)
for name in dict.fromkeys(k[0] for k in ns['TELL']): print(f"{name}: taken for an image {ns['TELL'][name,True]}, refused {ns['TELL'][name,False]}")
