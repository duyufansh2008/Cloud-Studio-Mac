#import <Foundation/Foundation.h>
#import <CoreAudio/CoreAudio.h>
#include <assert.h>
static UInt32 readProp(AudioObjectID obj,UInt32 key,UInt32 scope,void *dst,UInt32 size) {
 AudioObjectPropertyAddress a={key,scope,0};
 return AudioObjectGetPropertyData(obj,&a,0,NULL,&size,dst)==noErr?size:0;
}
static NSString *uid(AudioObjectID obj) {
 CFStringRef value=NULL;
 readProp(obj,kAudioDevicePropertyDeviceUID,kAudioObjectPropertyScopeGlobal,&value,sizeof(value));
 return CFBridgingRelease(value);
}
int main(void){@autoreleasepool{
 UInt32 g=kAudioObjectPropertyScopeGlobal, o=kAudioObjectPropertyScopeOutput;
 AudioObjectID def=0,dev[128];
 readProp(kAudioObjectSystemObject,kAudioHardwarePropertyDefaultOutputDevice,g,&def,sizeof(def));
 int n=readProp(kAudioObjectSystemObject,kAudioHardwarePropertyDevices,g,dev,sizeof(dev))/sizeof(dev[0]);
 for(int i=0;i<n;i++){
  if(![uid(dev[i]) isEqualToString:@"local.cloudstudio.Surround71_UID"])continue;
  printf("Found Cloud Studio 7.1, default output = %s\n",def==dev[i]?"yes":"no");
  unsigned char blob[2048];
  UInt32 size=readProp(dev[i],kAudioDevicePropertyPreferredChannelLayout,o,blob,sizeof(blob));
  assert(size>=offsetof(AudioChannelLayout,mChannelDescriptions)+8*sizeof(AudioChannelDescription));
  AudioChannelLayout *layout=(AudioChannelLayout*)blob;
  printf("layout %u, channels %u, labels",layout->mChannelLayoutTag,layout->mNumberChannelDescriptions);
  assert(layout->mNumberChannelDescriptions==8);
  int expected[]={1,2,3,4,5,6,33,34};
  for(int a=0;a<8;a++){int k=layout->mChannelDescriptions[a].mChannelLabel; printf(" %d",k);assert(k==expected[a]);}
  puts("");
  for(int j=0;j<2;j++){
    AudioObjectID stream=0;
    assert(readProp(dev[i],kAudioDevicePropertyStreams,j?o:kAudioObjectPropertyScopeInput,&stream,4)==4);
    AudioStreamBasicDescription fmt;
    assert(readProp(stream,kAudioStreamPropertyVirtualFormat,g,&fmt,sizeof(fmt))==sizeof(fmt));
    assert(fmt.mSampleRate==48000 && fmt.mChannelsPerFrame==8 && fmt.mFormatID==kAudioFormatLinearPCM);
    printf("%s %.0f Hz %u channels %u bits\n", j?"out":"in",fmt.mSampleRate,fmt.mChannelsPerFrame,fmt.mBitsPerChannel);
  }
  return 0;
 }
 return 1;
}}
