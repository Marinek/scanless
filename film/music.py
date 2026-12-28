import numpy as np,json,wave
sr=44100;P=json.load(open('out/plan.json'));T=P['total'];n=int(T*sr);rng=np.random.default_rng(4)
L=np.zeros(n+sr*4);R=L.copy();bpm=92;b=60/bpm
hz=lambda m:440*2**((m-69)/12)
def add(x,t,pan,g):
    i=int(t*sr); 
    if i>=n: return
    x=x[:len(L)-i]; L[i:i+len(x)]+=x*g*np.cos(pan*np.pi/2); R[i:i+len(x)]+=x*g*np.sin(pan*np.pi/2)
def pad(m,d,det):
    t=np.arange(int((d+1.2)*sr))/sr; f=hz(m)*(1+det)
    x=sum(np.sin(2*np.pi*f*k*t+k)*a for k,a in ((1,1),(2,.28),(3,.1),(4,.04)))
    return x*np.minimum(1,t/.7)*np.clip((d+1.2-t)/1.2,0,1)*(1+.12*np.sin(2*np.pi*.23*t))
def pluck(m):
    t=np.arange(int(1.4*sr))/sr;f=hz(m)
    return (np.sin(2*np.pi*f*t)*np.exp(-t*4)+.35*np.sin(4*np.pi*f*t)*np.exp(-t*8)+.1*np.sin(2*np.pi*f*4*t)*np.exp(-t*16))*np.minimum(1,t/.004)
def kick():
    t=np.arange(int(.3*sr))/sr; return np.sin(2*np.pi*(48*t+3.2*(1-np.exp(-t*28))))*np.exp(-t*13)*np.minimum(1,t/.003)
def hat():
    t=np.arange(int(.05*sr))/sr; return np.diff(rng.normal(size=len(t)+1))*np.exp(-t*90)
CH=[(38,[62,66,69,73]),(35,[62,66,69,71]),(43,[62,67,71,74]),(45,[61,64,69,71])]
bar=4*b;k=0;t=0;end=P['scenes'][-1]['start'];lastbar=None
while t<T-3:
    root,ch=CH[k%4]
    if t+bar>=T-3: root,ch=CH[0]
    for j,m in enumerate(ch):
        add(pad(m,bar,.0015),t,.25+.15*j,.045); add(pad(m,bar,-.0015),t,.75-.15*j,.045)
    add(pad(root,bar,0),t,.5,.11)
    if t>5:
        for s in range(8):
            if t+s*b/2<T-4: add(pluck(ch[[0,2,1,3,2,1,3,2][s]]+12),t+s*b/2,.3+.4*(s%2),.055+.02*(s==0))
        if t+bar<end+1:
            for s in (0,2): add(kick(),t+s*b,.5,.2)
            for s in range(4): add(hat(),t+(s+.5)*b,.6,.018)
    t+=bar;k+=1
def echo(x,d,g):
    y=x.copy()
    for i in range(1,5): s=int(d*i*sr); y[s:]+=x[:-s]*g**i
    return y
M=np.stack([echo(L,b*.75,.33),echo(R,b*.5,.33)])[:,:n]
M*=np.minimum(1,np.arange(n)/sr/1.2)*np.clip((T-np.arange(n)/sr)/2.6,0,1)
V=np.zeros(n)
for s in P['scenes']:
    f=wave.open(f"out/vo-{s['k']}.wav");x=np.frombuffer(f.readframes(f.getnframes()),'<i2')/32768;i=int(s['vo']*sr);x=x[:n-i];V[i:i+len(x)]+=x
a=np.abs(V).reshape(-1)
hop=441;env=np.array([a[i:i+hop].max() for i in range(0,n,hop)]);act=(env>.02).astype(float)
ker=np.ones(70)/70;duck=1-.5*np.clip(np.convolve(act,ker,'same')*1.6,0,1);duck=np.interp(np.arange(n),np.arange(len(duck))*hop,duck)
rms=lambda x:np.sqrt((x[np.abs(x)>.001]**2).mean())
V*=.12/rms(V);M*=.05/rms(M);print('music under voice dB',20*np.log10(.05*.5/.12))
X=M*duck+V;X=np.tanh(X*1.05)/1.05;X*=min(1,.93/np.abs(X).max())
w=wave.open('out/mix.wav','wb');w.setnchannels(2);w.setsampwidth(2);w.setframerate(sr);w.writeframes((X.T*32767).astype('<i2').tobytes());w.close();print('ok',n/sr)
