// Signalsmith Stretch with 2x FFT zero padding. This spends more CPU on
// resolving low harmonics without lengthening the analysis window.
#define SIGNALSMITH_USE_ACCELERATE 1
#include "Pitch.h"
#include "signalsmith-stretch.h"

struct Pitch {
  signalsmith::stretch::SignalsmithStretch<float> stretch{1};
  float mono[512], result[512];
  float sr, lastShift=100, lastFormant=100, mod=0, phase=0;
  bool engaged=false;
  int latency=0, silent=0;
};
Pitch *pitchNew(double sr, int detail, int *latency) {
  *latency=0;
  if (sr<32000 || sr>96000) return nullptr;
  Pitch *p=nullptr;
  try {
    p=new Pitch;
    p->sr=sr;
    int n=(detail?2048:1536)*(sr>64000?2:1);
    auto &s=p->stretch;
    s.configure(1,n,n/4,false);
    s.setFormantBase(155.f/sr);
    p->latency=*latency=s.inputLatency()+s.outputLatency();
    s.setTransposeSemitones(3);
    s.setFormantSemitones(1,true);
    for(int i=0;i<512;i++) p->mono[i]=.01f*std::sin(0.05f*i);
    float *in[]={p->mono}, *out[]={p->result};
    for(int j=0;j<12;j++) s.process(in,512,out,512);
    s.reset();
    return p;
  } catch (...) { delete p;return nullptr; }
}
void pitchDelete(Pitch *p) {delete p;}
void pitchRun(Pitch *p,float *data,int frames,float shift,float formant,float robot,int on) {
  if (!p) return;
  // Drain old audio with zeroes after bypass. Re-enabling never plays a
  // phrase from the previous session or passes the unshifted microphone.
  if (!on && !p->engaged && !p->silent) return;
  if(p->engaged!=bool(on)){
    p->engaged=on;
    p->silent=on?0:p->latency*3;
    p->phase=0;
    p->mod=robot;
  }
  auto &s=p->stretch;
  if(shift!=p->lastShift || formant!=p->lastFormant){
    s.setTransposeSemitones(shift);
    s.setFormantSemitones(formant,true);
    p->lastShift=shift;
    p->lastFormant=formant;
  }
  float *in[]={p->mono}, *out[]={p->result};
  for(int pos=0;pos<frames;pos+=512){
    int n=std::min(512,frames-pos);
    for(int i=0;i<n;i++) p->mono[i]=on?data[2*(pos+i)]:0;
    s.process(in,n,out,n);
    if (!on){p->silent=std::max(0,p->silent-n);continue;}
    for(int i=0;i<n;i++){
      float y=p->result[i];
      p->mod+=(robot-p->mod)*.005f;
      if(p->mod>0.0001f) {
        y*=1+p->mod*(1.35f*std::sin(p->phase)-1);
        p->phase+=float(2*M_PI)*68/p->sr;
        if(p->phase>float(2*M_PI))p->phase-=float(2*M_PI);
      }
      data[2*(pos+i)]=std::isfinite(y)?y:0;
    }
  }
}
