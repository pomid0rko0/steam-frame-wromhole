# along.py <k|cells|both|now> <throats> <scenes> <joints: in|out|both eyes>: eyes a hair under (or over) a side of a cube (or a ball's top) by a joint of the way, rays all but along that side: what only the fault has wrong
import os; import in_flake
import sys, time, math, pickle; sys.path.insert(0,'ref')
import numpy as np, moderngl, test_bodies as tb, app
tg=tb.tg; A=tb.SPOILT+tb.SAME; C2=('zone_cell','last || within && began ||','last ||','near || within && began;','near;'); F2=('zone_face','return s <= 1.1 && (inside ||','return s <= 1.1 && !inside && (false ||')
k=sys.argv[1]; X={'cells':C2,'34':F2}; spoilt=X[k] if k in X else A[int(k)][2:-1]; where_=sys.argv[4]; found=0; T_=lambda v: tuple(float(x) for x in np.ravel(v)); print(k,spoilt,flush=True)
def scene(S,rng):
    joint=S.Lc if (S.Lc>0 and rng.uniform()<.6) else S.L; side=rng.choice([-1.,1.]); el=float(np.float32(side*max(joint+rng.choice([-1,1])*math.exp(rng.uniform(math.log(.002),math.log(.15))),2e-3))); en=np.asarray(tg.frame(rng)[0],'f4').astype(float)
    size=float(np.float32(min(rng.choice([.25,.15,.075,.05]),.5*S.rho0))); eye=np.r_[float(S.r(abs(el)))*en,float(S.w(el))]; cube=True
    C,E=tb.body_at(S,rng,el+rng.uniform(-.5,.5)*size,tg.unit(en+.5*size*rng.uniform(-1,1,3)/float(S.r(abs(el))))); hair=(1 if where_=='in' else -1)*math.exp(rng.uniform(math.log(1e-5),math.log(2e-3))); m=int(rng.integers(3)); sg=rng.choice([-1.,1.])
    for _ in range(6):
        C=C+((eye-C)@E[m]-sg*(size-hair))*E[m]; l=tg.l_of(S,C); C=np.r_[float(S.r(abs(l)))*tg.unit(C[:3]),float(S.w(l))]; N=tg.normal4(S,C); V=[]
        for v in (E[m],E[(m+1)%3]):
            for q in (N,*V): v=v-v@q*q
            V.append(tg.unit(v))
        V.append(tb.cross4(V[0],V[1],N)); E=E.copy(); E[m],E[(m+1)%3],E[(m+2)%3],E[3]=V[0],V[1],V[2],N
    C=C.astype('f4').astype(float); E=E.astype('f4').astype(float); return el,en,C,E,size,cube,m,eye
for q in sys.argv[2].split(','):
    s=tb.SHAPES[int(q)]; S=tb.space(s); up=app.uploads([(s[0],s[1]+.5*s[2],s[1])])[0]; mk=lambda *sp: tb.Pixels(moderngl.create_standalone_context(backend='egl',require=430),up,*sp); G,B=mk(),mk(spoilt); rng=np.random.default_rng([int(q),len(k),5]); t0=time.time(); ask=cand=used=0
    for j in range(int(sys.argv[3])):
        rng=np.random.default_rng([int(q),len(k),j,int(sys.argv[5])])
        el,en,C,E,size,cube,m,eye=scene(S,rng); g=float(tb.outside(False,eye[None],C,E,size)[0]); off=C[:3]-(C[:3]@en)*en
        if np.linalg.norm(off)<1e-3 or (g<0)!=(where_=='in') or abs(g)<2e-6: continue
        used+=1; t=tg.unit(off); u=np.cross(en,t); side=math.copysign(1,el); out_=np.r_[float(S.dr(el))*en,float(S.dw(el))]*side; n3=np.array([E[m]@out_,E[m]@np.r_[t,0.],E[m]@np.r_[u,0.]]); n3/=np.linalg.norm(n3)
        v=rng.normal(size=(4000,3)); v-=(v@n3)[:,None]*n3; v/=np.linalg.norm(v,axis=1)[:,None]; v=v+(rng.choice([1e-4,1e-3,1e-2],4000)*rng.normal(size=4000))[:,None]*n3; v/=np.linalg.norm(v,axis=1)[:,None]; chi=np.arccos(np.clip(v[:,0],-1,1)); ang=np.arctan2(v[:,2],v[:,1]); G.eye=B.eye=j&1
        for lk in (1,-1):
            to=np.array([lk*side,0.,0.]); cam=np.array([*tg.frame_of(to),-to]); ok=(np.cos(chi)*lk>.13)&(chi>2e-3)&(chi<math.pi-2e-3); c,a=chi[ok],ang[ok]; r=[]
            if not len(c): continue
            for P in (G,B): n,st=P.work_out(S,el,en,C,E,size,cube,cam,8.0); r.append(P.shown(c,a,en,t,u,P.drawn(n,st))[0] if P.fits else None)
            if r[0] is None or r[1] is None: continue
            p,w=r; fa,fb=np.isfinite(p),np.isfinite(w); d=np.flatnonzero((fa!=fb)|(fa&fb&(np.abs(np.where(fa,p,0)-np.where(fb,w,0))>1e-3+2e-3*np.where(fa,p,0)))); ask+=len(c); cand+=len(d)
            for i in rng.permutation(d)[:8]:
                kept=(float(el),T_(en),T_(C),T_(E),float(size),float(c[i]),T_(math.cos(a[i])*t+math.sin(a[i])*u)); wb=tb.asked_again(S,B,'x',*kept)
                wg=tb.asked_again(S,G,'x',*kept); print('   differs',q,'scene',j,'whole %.5f'%p[i],wg[:2],'spoilt %.5f'%w[i],wb[:2],flush=True); held=lambda w: [x for x in w if 'missed' in x or 'off the body' in x]; wb,wg=held(wb),held(wg); pickle.dump((s,*kept),open(f'/tmp/dif{k}_{q}_{j}_{cand}_{i}.pkl','wb'))
                if not wb or wg: continue
                found+=1; print('KEPT',repr((s,*kept)),flush=True); print('FOUND',q,s,'scene',j,len(wb),wb[0],'whole %.4f spoilt %.4f'%(p[i],w[i]),flush=True); pickle.dump((s,*kept),open(f'/tmp/ray{k}_{found}.pkl','wb')); break
        if found>=3: break
    print(q,s,'scenes',used,'rays',ask,'differ',cand,'found',found,'%.0f s'%(time.time()-t0),flush=True)
    if found>=3: break
