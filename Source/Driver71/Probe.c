#include <CoreAudio/AudioServerPlugIn.h>
#include <dlfcn.h>
#include <assert.h>
#include <stdio.h>
int main(int argc,char**argv){
  assert(argc==2);
  void *m=dlopen(argv[1],RTLD_NOW|RTLD_LOCAL);if(!m){puts(dlerror());return 1;}
  void*(*factory)(CFAllocatorRef,CFUUIDRef)=dlsym(m,"CloudSurroundCreate");assert(factory);
  AudioServerPlugInDriverRef ref=factory(NULL,kAudioServerPlugInTypeUUID);assert(ref);
  AudioObjectPropertyAddress address={kAudioDevicePropertyPreferredChannelLayout,kAudioObjectPropertyScopeOutput,0};
  unsigned char data[2048];UInt32 size=0;
  assert(!(*ref)->GetPropertyData(ref,3,0,&address,0,NULL,sizeof(data),&size,data));
  AudioChannelLayout *layout=(AudioChannelLayout*)data;
  assert(layout->mNumberChannelDescriptions==8);
  int expected[]={1,2,3,4,5,6,33,34};
  for(int i=0;i<8;i++) assert(layout->mChannelDescriptions[i].mChannelLabel==expected[i]);
  AudioStreamBasicDescription fmt;
  address.mSelector=kAudioStreamPropertyPhysicalFormat;address.mScope=kAudioObjectPropertyScopeGlobal;
  for(int i=4;i<=7;i+=3){
    assert(!(*ref)->GetPropertyData(ref,i,0,&address,0,NULL,sizeof(fmt),&size,&fmt));
    assert(fmt.mChannelsPerFrame==8 && fmt.mBytesPerFrame==32 && fmt.mSampleRate==48000);
  }
  CFStringRef uid=NULL;address.mSelector=kAudioDevicePropertyDeviceUID;
  assert(!(*ref)->GetPropertyData(ref,3,0,&address,0,NULL,sizeof(uid),&size,&uid));
  assert(CFEqual(uid,CFSTR("local.cloudstudio.Surround71_UID")));
  CFRelease(uid);
  puts("PASS • factory, UID, 48 kHz Float32 8 in / 8 out, L R C LFE Ls Rs Rls Rrs");
  return 0;
}
