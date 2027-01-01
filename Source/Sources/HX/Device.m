#import <CoreAudio/CoreAudio.h>
#import <Foundation/Foundation.h>
#import <IOKit/hid/IOHIDManager.h>
#include <unistd.h>
static IOHIDDeviceRef device;
static uint8_t buf[128], reply[64];
static int expected, got;
static void receive(void *ctx, IOReturn result, void *sender, IOHIDReportType t,
                    uint32_t rid, uint8_t *p, CFIndex n) {
  if (!result && n >= 7 && p[0] == 12 && p[1] == 2 && p[2] == 3 && p[3] == 1 &&
      p[5] == expected) {
    memcpy(reply, p, MIN(n, 64));
    got = (int)MIN(n, 64);
  }
}
static int openHID(BOOL cable) {
  @autoreleasepool {
    IOHIDManagerRef m = IOHIDManagerCreate(NULL, 0);
    IOHIDManagerSetDeviceMatching(
        m, (__bridge CFDictionaryRef) @{
          @"VendorID" : @1008,
          @"ProductID" : @(cable ? 460 : 716),
          @"DeviceUsagePage" : @(cable ? 449 : 448),
          @"DeviceUsage" : @1,
          @"Transport" : @"USB"
        });
    NSSet *set = CFBridgingRelease(IOHIDManagerCopyDevices(m));
    if (set.count == 1)
      device = (IOHIDDeviceRef)CFRetain((__bridge CFTypeRef)set.anyObject);
    CFRelease(m);
    if (!device)
      return -1;
    int err = IOHIDDeviceOpen(device, 0);
    if (err) {
      CFRelease(device);
      device = NULL;
      return err;
    }
    IOHIDDeviceScheduleWithRunLoop(device, CFRunLoopGetCurrent(),
                                   kCFRunLoopDefaultMode);
    IOHIDDeviceRegisterInputReportCallback(device, buf, sizeof(buf), receive,
                                           NULL);
    return 0;
  }
}
int connectHX(void) { return openHID(NO); }
void endHX(void) {
  if (!device)
    return;
  IOHIDDeviceUnscheduleFromRunLoop(device, CFRunLoopGetCurrent(),
                                   kCFRunLoopDefaultMode);
  IOHIDDeviceClose(device, 0);
  CFRelease(device);
  device = NULL;
}
static int sendHX(int read, int op, int a, int b, int c, int d) {
  uint8_t p[64] = {12, 2, 3, read, 0, op, a, b, c, d};
  return IOHIDDeviceSetReport(device, kIOHIDReportTypeOutput, 12, p, 64);
}
static int queryTime(int op, int param, int ticks) {
  expected = op;
  got = 0;
  memset(reply, 0, 64);
  if (sendHX(1, op, param, 0, 0, 0))
    return -1;
  for (int i = 0; i < ticks && !got; i++)
    CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0.01, false);
  return got ? reply[6] : -1;
}
static int query(int op, int param) { return queryTime(op, param, 100); }
#include "include/HX.h"
#include <math.h>
// Only call from a single serial queue. Link state is a dongle reply,
// independent of firmware forwarding headset responses.
// Airoha vendor collection. This path only permits battery and documented
// settings reads. HID report 7 is a polled byte stream, not an interrupt.
static int readChunk(uint8_t *data) {
  CFIndex len = 62;
  memset(data, 0, 62);
  data[0] = 7;
  int err = IOHIDDeviceGetReport(device, kIOHIDReportTypeInput, 7, data, &len);
  if (err || len < 3 || data[0] != 7 || data[1] > 59 || data[1] + 3 > len)
    return -1;
  return data[1];
}
static int raceQuery(int module) {
  if (module != 0 && module != 1 && module != 7 && module != 6)
    return -1;
  uint8_t data[62];
  for (int i = 0; i < 8; i++) {
    int n = readChunk(data);
    if (n < 0)
      return -1;
    if (!n)
      break;
    if (i == 7)
      return -1;
  }
  const int cmd = module ? 0x2c83 : 0x0cd6;
  uint8_t req[62] = {6, module ? 8 : 7, 0x80,     5,      0x5a, module ? 4 : 3,
                     0, cmd & 255,      cmd >> 8, module, 0};
  if (IOHIDDeviceSetReport(device, kIOHIDReportTypeOutput, 6, req, 62))
    return -1;
  uint8_t stream[1024];
  int used = 0;
  for (int i = 0; i < 16; i++) {
    CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0.028, false);
    int n = readChunk(data);
    if (n < 0)
      return -1;
    if (!n || data[2] != 0x80)
      continue;
    if (used + n > sizeof(stream))
      return -1;
    memcpy(stream + used, data + 3, n);
    used += n;
    for (int j = 0; j + 7 <= used; j++) {
      uint8_t *p = stream + j;
      if (p[0] != 5 || p[1] != (module ? 0x5b : 0x5d) ||
          (p[4] | (p[5] << 8)) != cmd)
        continue;
      int size = p[2] | (p[3] << 8);
      if (size < 3 || size > 24 || j + 4 + size > used)
        continue;
      if (p[6] != 0)
        return -1;
      if (!module && size == 5 && p[7] == 0 && p[8] <= 100)
        return p[8];
      if (!module || size < 6 || p[7] != module || p[8])
        continue;
      if (module == 1 && size == 13) {
        int seconds = p[15] | (p[16] << 8);
        if (seconds == 0x7ac0)
          return 0;
        if (seconds >= 60 && seconds <= 5400 && seconds % 60 == 0)
          return seconds / 60;
      }
      if (module == 7 && size == 6 && p[9] <= 1)
        return p[9];
      if (module == 6 && size == 7)
        return (int16_t)(p[9] | (p[10] << 8)) + 128;
    }
  }
  return -1;
}

static int raceRead(int module) {
  int result = raceQuery(module);
  if (result >= 0)
    return result;
  usleep(40000);
  return raceQuery(module);
}
static int wiredVersion(void) {
  @autoreleasepool {
    IOHIDManagerRef m = IOHIDManagerCreate(NULL, 0);
    IOHIDManagerSetDeviceMatching(
        m, (__bridge CFDictionaryRef) @{
          @"VendorID" : @1008,
          @"ProductID" : @460,
          @"DeviceUsagePage" : @449,
          @"DeviceUsage" : @1,
          @"Transport" : @"USB"
        });
    NSSet *set = CFBridgingRelease(IOHIDManagerCopyDevices(m));
    int v = 0;
    if (set.count == 1)
      v = [(__bridge NSNumber *)IOHIDDeviceGetProperty(
          (__bridge IOHIDDeviceRef)set.anyObject, CFSTR("VersionNumber"))
          intValue];
    CFRelease(m);
    return v;
  }
}
// The cable may belong to a different headset. Only fall back to it if
// there is no dongle at all, and never enable any writes on that path.
static void readCableBattery(HXState *s) {
  if (s->wired == 0 || openHID(YES) != 0)
    return;
  int p = raceRead(0);
  if (p >= 0) {
    s->percent = p;
    s->source = 3;
  }
  endHX();
}
HXState hxRead(void) {
  HXState s = {0, -1, -1, -1, -1, -1, -1, -1, -1, 0, 0, 0, -1};
  s.wired = wiredVersion();
  s.status = connectHX();
  if (s.status) {
    if (s.status == -1)
      readCableBattery(&s);
    return s;
  }
  s.rev = [(__bridge NSNumber *)IOHIDDeviceGetProperty(
      device, CFSTR("VersionNumber")) intValue];
  s.link = query(2, 0);
  if (s.link == 2) {
    int p = raceRead(0);

    if (p >= 0) {
      s.percent = p;
      s.source = 2;
      s.monitor = raceRead(7);
      s.minutes = raceRead(1);
      int level = raceRead(6);
      if (level >= 118 && level <= 130)
        s.monitorIndex = level - 118;
    }
    // The original 0x0C channel may also work on a different enumeration.
    int direct = queryTime(6, 0, p < 0 ? 85 : 14);
    if (direct >= 0 && direct <= 100 && got >= 9) {
      s.percent = direct;
      s.source = 1;
      s.mv = reply[7] * 256 + reply[8];
      int charge = query(0x48, 0);
      if (charge == 0 || charge == 1)
        s.charging = charge;
      int mic = query(4, 0);
      if (mic == 0 || mic == 1)
        s.mic = mic;
      int monitor = query(0x16, 0);
      if (monitor == 0 || monitor == 1)
        s.monitor = monitor;
      int prompt = query(0x14, 0);
      if (prompt == 0 || prompt == 1)
        s.prompt = prompt;
      if (query(0x4b, 0) >= 0 && got >= 8) {
        int secs = reply[6] * 256 + reply[7];
        if (secs == 0x7ac0)
          s.minutes = 0;
        else if (secs > 0 && secs <= 5400 && secs % 60 == 0)
          s.minutes = secs / 60;
      }
    }
  }
  endHX();
  return s;
}
// op 0x5f receives a signed value in hundredths of one dB.
int hxPacket(int op, int value, int index, uint8_t *p) {
  memset(p, 0, 64);
  p[0] = 12;
  p[1] = 2;
  p[2] = 3;
  p[5] = op;
  switch (op) {
  case 0x0d:
  case 0x0b:
    if (value != 0 && value != 1)
      return -1;
    p[6] = value;
    break;
  case 0x44:
    if (value < 0 || value > 12)
      return -1;
    p[6] = (uint8_t)(value - 6);
    break;
  case 0x4a: {
    if (value != 0 && value != 10 && value != 20 && value != 30)
      return -1;
    uint16_t delay = value ? 60 * value : 0x7ac0;
    p[6] = delay >> 8;
    p[7] = delay;
    break;
  }
  case 0x5f: {
    if (index < 0 || index > 9 || value < -800 || value > 800)
      return -1;
    uint16_t db = (uint16_t)value;
    p[6] = index;
    p[7] = db >> 8;
    p[8] = db;
    p[9] = index == 9;
    break;
  }
  default:
    return -1;
  }
  return 0;
}
// The de-pop flag marks the final packet of this update, even for one band.
int hxSingleBand(int index, double db) {
  if (!isfinite(db) || fabs(db) > 8)
    return -1;
  uint8_t p[64];
  if (hxPacket(95, (int)lround(db * 100), index, p))
    return -1;
  p[9] = 1;
  int e = connectHX();
  if (e)
    return e;
  e = query(2, 0) == 2
          ? IOHIDDeviceSetReport(device, kIOHIDReportTypeOutput, 12, p, 64)
          : -2;
  endHX();
  return e;
}
int hxCommand(int op, int value, const double *eq) {
  uint8_t p[10][64];
  int n = op == 0x5f ? 10 : 1;
  for (int i = 0; i < n; i++) {
    if (n == 10) {
      if (!eq || !isfinite(eq[i]) || fabs(eq[i]) > 8)
        return -1;
      value = (int)lround(eq[i] * 100);
    }
    if (hxPacket(op, value, i, p[i]))
      return -1;
  }
  int e = connectHX();
  if (e)
    return e;
  if (query(2, 0) != 2) {
    endHX();
    return -2;
  }
  for (int i = 0; i < n; i++) {
    e = IOHIDDeviceSetReport(device, kIOHIDReportTypeOutput, 12, p[i], 64);
    if (e)
      break;
    usleep(18000);
  }
  if (!e && n == 1) {
    usleep(100000);
    if (op == 68) {
      int observed = raceRead(6);
      endHX();
      return observed < 0 ? 0 : (observed - 118 == value ? 1 : -3);
    }
    if (op == 13 || op == 74) {
      int observed = raceRead(op == 13 ? 7 : 1);
      if (observed != value) {
        usleep(250000);
        observed = raceRead(op == 13 ? 7 : 1);
      }
      if (observed >= 0) {
        endHX();
        return observed == value ? 1 : -3;
      }
    }
    int a = query(op == 13 ? 0x16 : op == 11 ? 0x14 : 0x4b, 0);
    if (a >= 0 && (op != 0x4a || got >= 8)) {
      e = (a == p[0][6] && (op != 0x4a || reply[7] == p[0][7])) ? 1 : -3;
    }
  }
  endHX();
  return e;
}
