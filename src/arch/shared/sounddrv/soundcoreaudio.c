/* Modified by r3Silic0n (Csaba Virag) for the native macOS (Aqua) version, last change 2026-12-31 */
/*
 * soundcoreaudio.c - Implementation of the CoreAudio sound device.
 *
 * Written by
 *  Michael Klein <michael.klein@puffin.lb.shuttle.de>
 *  Christian Vogelgsang <C.Vogelgsang@web.de> (Ported to Intel Mac)
 *  David Hogan <david.q.hogan@gmail.com>
 *
 * This file is part of VICE, the Versatile Commodore Emulator.
 * See README for copyright notice.
 *
 *  This program is free software; you can redistribute it and/or modify
 *  it under the terms of the GNU General Public License as published by
 *  the Free Software Foundation; either version 2 of the License, or
 *  (at your option) any later version.
 *
 *  This program is distributed in the hope that it will be useful,
 *  but WITHOUT ANY WARRANTY; without even the implied warranty of
 *  MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
 *  GNU General Public License for more details.
 *
 *  You should have received a copy of the GNU General Public License
 *  along with this program; if not, write to the Free Software
 *  Foundation, Inc., 59 Temple Place, Suite 330, Boston, MA
 *  02111-1307  USA.
 *
 */

/*
 * Notation Hints:
 *
 * Mac OS X Audio:
 *  1 Packet = 1 Frame
 *  1 Frame  = 1 or 2 Samples (SWORD)  1:mono SID, 2:stereo SID
 *  1 Slice  = n Frames
 *
 * VICE Audio:
 *  1 Fragment = n Frames     (n=fragsize)
 *  Soundbuffer = m Fragments (m=fragnum)
 *
 * VICE Fragment = CoreAudio Slice
 */

#include "vice.h"

#ifdef USE_COREAUDIO

#include <AudioToolbox/AudioToolbox.h>
#include <CoreAudio/CoreAudio.h>
#include <stdatomic.h>
#include <libkern/OSAtomic.h>
#include <os/lock.h>
#include <pthread.h>
#include <sys/time.h>
#include <unistd.h>

#include "archdep.h"
#include "lib.h"
#include "log.h"
#include "sound.h"
#include "vsyncapi.h"

/*
 * Threads
 *
 * Calls to Core Audio can take seconds or never return, above all with Bluetooth, and a device
 * that was started may never ask for sound. The emulation must not wait for either. So
 *  - all calls that deal with the device are made by a thread of their own (device_thread),
 *    which brings the device to the state that's wanted,
 *  - the emulation only fills the buffer. If nobody takes the sound out of it, that's
 *    done by the clock (pace),
 *  - the device's callback uses the buffer only while it holds ring_lock and it's connected.
 */

/* resolved device id; only for device_thread */
static AudioDeviceID device = kAudioDeviceUnknown;

static os_unfair_lock ring_lock = OS_UNFAIR_LOCK_INIT;
static int connected = 0;                       /* the buffer may be read */
static unsigned int ring_generation = 0;        /* the parameters the buffer was made for ... */
static unsigned int device_generation = 0;      /* ... and those of the open device */

/* what the open device was told to expect */
static int device_channels = 1;

/* counts how often the device has asked for sound */
static atomic_uint renders;

/* fragments the device needs at once, if that's more than one */
static atomic_int least_count;

/* the cyclic buffer containing m fragments */
static volatile int16_t *ringbuffer;

/* the buffer used to pass non cyclic data to the driver  */
static uint8_t *copybuffer;
static int copybuffer_size_bytes;

/* current read position: no. of fragment in soundbuffer */
static int read_position;

/* the next position to write: no. of fragment in soundbuffer */
static int write_position;

/* current number of fragments in buffer */
static atomic_int fragments_in_queue;

/* samples left in current fragment */
static int frames_left_in_fragment;



/* frames in fragment  */
static unsigned int frames_in_fragment;

/* Size of fragment (bytes).  */
static unsigned int bytes_in_fragment;

/* Size of fragment (SWORDs) */
static unsigned int swords_in_fragment;

/* frames per second */
static unsigned int wanted_rate;

/* total number of fragments */
static unsigned int fragment_count;

#ifdef VICE_COCOA_UI
/* The buffer has room for more than what is normally used. It's filled while AppKit may
 * keep the main thread busy (menus, resizing), and given back slowly, so the emulation
 * only runs a bit slower for a moment and doesn't stop. */
#define RESERVE_MS      160
#define GIVE_BACK_MS    2500
static unsigned int reserve_count = 0;      /* fragments */
static unsigned int fragments_per_second = 0;
static int playing = 0;
static int reserve_wanted = 0;
static int reserve_used = 0;
static tick_t reserve_end;

static unsigned int reserve_now(void)
{
    tick_t passed;

    if (reserve_wanted) {
        return reserve_count;
    }
    if (reserve_used) {
        passed = tick_now() - reserve_end;
        if (passed < tick_per_second() / 1000 * GIVE_BACK_MS) {
            return (unsigned int)(reserve_count * (1.0 - (double)passed / (tick_per_second() / 1000 * GIVE_BACK_MS)));
        }
        reserve_used = 0;
    }
    return 0;
}

void sound_coreaudio_reserve(int on)
{
    if (!on && reserve_wanted) {
        reserve_end = tick_now();
        reserve_used = 1;
    }
    reserve_wanted = on;
}

static void pace(void);
static int room_count(void);

/* ms of sound that still fit, -1: it isn't playing */
int sound_coreaudio_room(void)
{
    int room;

    if (!playing || fragments_per_second == 0) {
        return -1;
    }
    pace();
    room = room_count() - fragments_in_queue;
    return room > 0 ? (int)(room * 1000L / fragments_per_second) : 0;
}

/* how often there was no sound left to play */
static atomic_int gaps;

int sound_coreaudio_gaps(void)
{
    return atomic_load(&gaps);
}

/* ms of sound in store */
int sound_coreaudio_store(void)
{
    return fragments_per_second > 0 ? (int)(fragments_in_queue * 1000L / fragments_per_second) : 0;
}

#define RING_COUNT  (fragment_count + reserve_count)

static int room_count(void)
{
    int count = (int)(fragment_count + reserve_now()), least = atomic_load(&least_count);

    if (count < least) {
        count = least;
    }
    return count < (int)RING_COUNT ? count : (int)RING_COUNT;
}
#define ROOM_COUNT  room_count()
#else
#define RING_COUNT  fragment_count
#define ROOM_COUNT  fragment_count
#endif

/* number of interleaved channels (mono SID=1, stereo SID=2) */
static int in_channels;



/* ----- Audio Converter ------------------------------------------------ */

static AudioConverterRef converter;

/* What the emulation wants from the device. Protected by device_lock. */
static struct {
    int open, running, sleep;
    int check;                      /* the devices of the Mac have changed */
    int reopen;                     /* the device doesn't take any sound */
    unsigned int generation;
    AudioStreamBasicDescription in;
    unsigned int frames;            /* of a fragment */
    char *name;                     /* NULL: the default device */
} wanted;
static pthread_mutex_t device_lock = PTHREAD_MUTEX_INITIALIZER;
static pthread_cond_t device_cond = PTHREAD_COND_INITIALIZER;
static unsigned int orders = 0, orders_done = 0;

static void *device_thread(void *unused);

/* with device_lock */
static void wake_device_thread(void)
{
    static int started = 0;
    pthread_t thread;

    orders++;
    if (!started && pthread_create(&thread, NULL, device_thread, NULL) == 0) {
        pthread_detach(thread);
        started = 1;
    }
    pthread_cond_broadcast(&device_cond);
}

#ifdef VICE_COCOA_UI
/* The chips have a level that isn't 0 even if nothing is heard. Going to it at once at the
 * start, or to 0 and back if there's a gap, is a click. So the sound is faded in, and a jump
 * at either end of a gap is levelled out in some ms. */
#define FADE_SECONDS    0.3f
#define LEVEL_SECONDS   0.02f

static atomic_int fade_wanted = 1;

/* frames since something was heard */
#define QUIET   64
static atomic_uint quiet_frames;

/* seconds since something was heard */
int sound_coreaudio_silent(void)
{
    return fragments_per_second > 0 ? (int)(atomic_load(&quiet_frames) / (fragments_per_second * frames_in_fragment)) : 0;
}

/* The Mac doesn't go to sleep by itself while a program plays something, even if that's
 * silence. It may, if this is on. */
void sound_coreaudio_allow_sleep(int on)
{
    pthread_mutex_lock(&device_lock);
    if (on != wanted.sleep) {
        wanted.sleep = on;
        wake_device_thread();
    }
    pthread_mutex_unlock(&device_lock);
}

static void smooth(int16_t *samples, unsigned int frames, unsigned int silent)
{
    static float offset[2], fade = 0.0f;
    static int last[2], in_gap = 1, waiting = 1;
    const float rate = (float)(fragments_per_second * frames_in_fragment + 1);
    const float decay = 1.0f - 1.0f / (rate * LEVEL_SECONDS);
    int lowest = 32767, highest = -32768;
    unsigned int f, c;

    if (atomic_exchange(&fade_wanted, 0)) {
        offset[0] = offset[1] = 0.0f;
        last[0] = last[1] = 0;
        fade = 0.0f;
        in_gap = waiting = 1;
    }
    for (f = 0; f < frames; f++) {
        int gap = f < silent;

        for (c = 0; c < device_channels && c < 2; c++) {
            int16_t *sample = samples + f * device_channels + c;
            float out;

            if (gap != in_gap) {
                offset[c] += (float)(last[c] - *sample);
            }
            last[c] = *sample;
            if (c == 0 && !gap) {
                lowest = *sample < lowest ? *sample : lowest;
                highest = *sample > highest ? *sample : highest;
            }
            if (*sample != 0) {
                waiting = 0;
            }
            out = ((float)*sample + offset[c]) * fade;
            offset[c] *= decay;
            if (offset[c] < 0.5f && offset[c] > -0.5f) {
                offset[c] = 0.0f;
            }
            *sample = (int16_t)(out > 32767.0f ? 32767.0f : out < -32768.0f ? -32768.0f : out);
        }
        in_gap = gap;
        if (!waiting && fade < 1.0f) {
            fade += 1.0f / (rate * FADE_SECONDS);
            if (fade > 1.0f) {
                fade = 1.0f;
            }
        }
    }
    if (highest - lowest > QUIET) {
        atomic_store(&quiet_frames, 0);
    } else if (atomic_load(&quiet_frames) < 0x40000000) {
        atomic_fetch_add(&quiet_frames, frames);
    }
}
#endif

static OSStatus converter_input(AudioConverterRef inAudioConverter,
                                UInt32 * ioNumberDataPackets,
                                AudioBufferList * ioData,
                                AudioStreamPacketDescription** outDataPacketDescription,
                                void * inUserData)
{
    const unsigned int in_frame_byte_size = sizeof(int16_t) * device_channels;
    UInt32 needed_frames = *ioNumberDataPackets;
    int needed_bytes = needed_frames * in_frame_byte_size;
    int queued_frames;
    int queued_bytes;
    int locked, readable;

    int16_t *source;
    int16_t *dest;
#ifdef VICE_COCOA_UI
    unsigned int all_frames = needed_frames, silent_frames = 0;
#endif

    atomic_fetch_add(&renders, 1);

    /* ensure our copy buffer is large enough */
    if (needed_bytes > copybuffer_size_bytes) {
        lib_free(copybuffer);
        copybuffer_size_bytes = needed_bytes;
        copybuffer = lib_malloc(copybuffer_size_bytes);
        log_message(LOG_DEFAULT, "Copybuffer increase to %d bytes", copybuffer_size_bytes);
    }
    dest = (int16_t *)copybuffer;

    /* prepare return buffer */
    ioData->mBuffers[0].mNumberChannels = device_channels;
    ioData->mBuffers[0].mData = (void *)copybuffer;
    ioData->mBuffers[0].mDataByteSize = needed_bytes;
    ioData->mNumberBuffers = 1;

    /* Determine how much queued audio we have */
    locked = os_unfair_lock_trylock(&ring_lock);
    readable = locked && connected && ring_generation == device_generation;
    if (readable && fragments_in_queue) {
        queued_frames = frames_left_in_fragment + ((fragments_in_queue - 1) * frames_in_fragment);
    } else {
        queued_frames = 0;
    }
    queued_bytes = queued_frames * in_frame_byte_size;

    /* If we don't have enough audio queued, lead with silence */
    if (needed_bytes > queued_bytes) {
        memset(dest, 0, needed_bytes - queued_bytes);
#ifdef VICE_COCOA_UI
        if (readable) {
            atomic_fetch_add(&gaps, 1);
        }
        silent_frames = needed_frames - queued_frames;
#endif
        dest = (int16_t *)(copybuffer + needed_bytes - queued_bytes);

        needed_frames   -= needed_frames - queued_frames;
        needed_bytes    -= needed_bytes - queued_bytes;
    }

    while (readable && fragments_in_queue && needed_frames) {

        /*
         * Assemble a single block of samples for the converter
         */

        /* calc position in ring buffer */
        int sample_offset_in_fragment = frames_in_fragment - frames_left_in_fragment;
        source = (int16_t *)ringbuffer + (swords_in_fragment * read_position) + (sample_offset_in_fragment * device_channels);

        if (needed_frames < frames_left_in_fragment) {
            /* The current fragement has more than enough, so it will be read from again next time. */
            memcpy(dest, source, needed_frames * in_frame_byte_size);

            dest += needed_frames * device_channels;
            frames_left_in_fragment -= needed_frames;

            needed_frames = 0;
        } else {
            /* We'll need all the audio in the current frament. */
            memcpy(dest, source, frames_left_in_fragment * in_frame_byte_size);

            dest += frames_left_in_fragment * device_channels;
            needed_frames -= frames_left_in_fragment;
            frames_left_in_fragment = frames_in_fragment;

            read_position = (read_position + 1) % RING_COUNT;
            atomic_fetch_sub(&fragments_in_queue, 1);
        }
    }
    if (locked) {
        os_unfair_lock_unlock(&ring_lock);
    }

#ifdef VICE_COCOA_UI
    smooth((int16_t *)copybuffer, all_frames, silent_frames);
#endif

    return kAudioHardwareNoError;
}

static int converter_open(AudioStreamBasicDescription *in,
                          AudioStreamBasicDescription *out)
{
    OSStatus err;

    /* need to to sample rate conversion? */
    if (out->mSampleRate != in->mSampleRate) {
        log_message(LOG_DEFAULT, "sound (coreaudio_init): sampling rate conversion %dHz->%dHz",
                    (int)in->mSampleRate, (int)out->mSampleRate);
    }

    /* create a new audio converter */
    err = AudioConverterNew(in, out, &converter);
    if (err != noErr) {
        log_error(LOG_DEFAULT,
                  "sound (coreaudio_init): could not create AudioConverter: err=%d", (int)err);
        return -1;
    }

    /* duplicate mono stream to all output channels */
    if (in->mChannelsPerFrame == 1 && out->mChannelsPerFrame > 1) {
        Boolean writable;
        UInt32 size;
        err = AudioConverterGetPropertyInfo(converter, kAudioConverterChannelMap, &size, &writable);
        if (err == noErr && writable) {
            SInt32 * channel_map = lib_malloc(size);
            if (channel_map) {
                memset(channel_map, 0, size);
                AudioConverterSetProperty(converter, kAudioConverterChannelMap, size, channel_map);
                lib_free(channel_map);
            }
        }
    }

    return 0;
}

static void converter_close(void)
{
    if (converter) {
        AudioConverterDispose(converter);
        converter = NULL;
    }
}

static CFIndex string_buf_size_for_utf8_char_length(CFIndex utf8Chars)
{
    return utf8Chars * 4 + 1;
}

/* The device called `name', or the default device if it's NULL or not there. */
static int determine_output_device_id(const char *name, AudioDeviceID *result, int quiet)
{
    OSStatus err;
    UInt32 size, i, device_count;
    AudioDeviceID default_device = kAudioDeviceUnknown;
    AudioDeviceID *audio_devices;
    char *used = NULL;
    AudioObjectPropertyAddress property_address = {
        kAudioHardwarePropertyDefaultOutputDevice,
        kAudioObjectPropertyScopeGlobal,
        kAudioObjectPropertyElementMaster
    };

    size = sizeof(default_device);
    err = AudioObjectGetPropertyData(kAudioObjectSystemObject, &property_address, 0, NULL, &size, &default_device);
    if (err != kAudioHardwareNoError || default_device == kAudioDeviceUnknown) {
        if (!quiet) {
            log_error(LOG_DEFAULT, "sound (coreaudio_init): Failed to get default output device");
        }
        return -1;
    }
    *result = default_device;

    if (name && !quiet) {
        log_message(LOG_DEFAULT, "sound (coreaudio_init): Searching for audio output device: %s", name);
    }

    property_address.mSelector = kAudioHardwarePropertyDevices;
    size = 0;
    err = AudioObjectGetPropertyDataSize(kAudioObjectSystemObject, &property_address, 0, NULL, &size);
    if (err != kAudioHardwareNoError || size == 0) {
        return 0;
    }
    audio_devices = lib_calloc(1, size);
    err = AudioObjectGetPropertyData(kAudioObjectSystemObject, &property_address, 0, NULL, &size, audio_devices);
    device_count = err == kAudioHardwareNoError ? size / sizeof(AudioDeviceID) : 0;

    for (i = 0; i < device_count; i++) {
        CFStringRef device_name_ref = NULL;
        char *device_name;
        CFIndex buffer_size;

        /* A device may be gone again meanwhile, that's no reason to give up. */
        property_address.mSelector = kAudioDevicePropertyStreams;
        property_address.mScope = kAudioDevicePropertyScopeOutput;
        size = 0;
        err = AudioObjectGetPropertyDataSize(audio_devices[i], &property_address, 0, NULL, &size);
        if (err != kAudioHardwareNoError || size == 0) {
            continue;
        }
        size = sizeof(device_name_ref);
        property_address.mSelector = kAudioDevicePropertyDeviceNameCFString;
        err = AudioObjectGetPropertyData(audio_devices[i], &property_address, 0, NULL, &size, &device_name_ref);
        if (err != kAudioHardwareNoError || device_name_ref == NULL) {
            continue;
        }

        buffer_size = string_buf_size_for_utf8_char_length(CFStringGetLength(device_name_ref));
        device_name = lib_calloc(1, buffer_size);
        if (!CFStringGetCString(device_name_ref, device_name, buffer_size, kCFStringEncodingUTF8)) {
            strcpy(device_name, "");
        }
        CFRelease(device_name_ref);

        if (!quiet) {
            log_message(LOG_DEFAULT, "sound (coreaudio_init): Found output audio device: %s%s",
                        device_name, audio_devices[i] == default_device ? " (Default)" : "");
        }
        if (name && strcmp(name, device_name) == 0) {
            *result = audio_devices[i];
        }
        if (*result == audio_devices[i]) {
            lib_free(used);
            used = device_name;
        } else {
            lib_free(device_name);
        }
    }
    if (!quiet && used) {
        log_message(LOG_DEFAULT, "sound (coreaudio_init): Using output audio device: %s", used);
    }
    lib_free(used);
    lib_free(audio_devices);
    return 0;
}

/* ------ Audio Unit API ------------------------------------------------- */

#ifdef DEBUG
/* FIXME: this hack fixes the processing of <CoreServices/CoreServices.h>
   during a debug build. */
#undef DEBUG
#define DEBUG 1
#endif

#include <AudioUnit/AudioUnit.h>
#include <CoreServices/CoreServices.h>

static AudioUnit outputUnit;

static OSStatus audio_render(void *inRefCon,
                             AudioUnitRenderActionFlags  *ioActionFlags,
                             const AudioTimeStamp        *inTimeStamp,
                             UInt32 inBusNumber,
                             UInt32 inNumberFrames,
                             AudioBufferList             *ioData)
{
    UInt32 numFrames = inNumberFrames;
    return AudioConverterFillComplexBuffer(converter,
                                           converter_input,
                                           NULL,
                                           &numFrames,
                                           ioData,
                                           NULL);
}

/* the most that's expected to be asked for at once */
#define MOST_FRAMES     4096

static int audio_open(AudioStreamBasicDescription *in, const char *name, unsigned int fragment)
{
    OSStatus err;
    AudioComponentDescription desc;
    AudioStreamBasicDescription out;
    UInt32 size, frames;
    double needed;
    AudioComponent output_component;

    /* find the default audio component */
    desc.componentType = kAudioUnitType_Output;
    desc.componentSubType = kAudioUnitSubType_HALOutput;
    desc.componentManufacturer = kAudioUnitManufacturer_Apple;
    desc.componentFlags = 0;
    desc.componentFlagsMask = 0;

    output_component = AudioComponentFindNext(NULL, &desc);
    if (output_component == NULL) {
        log_error(LOG_DEFAULT, "sound (coreaudio_init): can't find HAL output component");
        return -1;
    }

    /* open audio component and enable output IO */
    err = AudioComponentInstanceNew(output_component, &outputUnit);
    if (err) {
        log_error(LOG_DEFAULT, "sound (coreaudio_init): error opening output unit");
        outputUnit = NULL;
        return -1;
    }

    /* select output device */
    if (determine_output_device_id(name, &device, 0)) {
        return -1;
    }

    err = AudioUnitSetProperty(outputUnit,
                               kAudioOutputUnitProperty_CurrentDevice,
                               kAudioUnitScope_Global,
                               0,
                               &device,
                               sizeof(device));
    if (err) {
        log_error(LOG_DEFAULT,
                  "sound (coreaudio_init): error setting device id");
        return -1;
    }

    /* Set up a callback function to generate output to the output unit */
    AURenderCallbackStruct input;
    input.inputProc = audio_render;
    input.inputProcRefCon = NULL;
    err = AudioUnitSetProperty(outputUnit,
                               kAudioUnitProperty_SetRenderCallback,
                               kAudioUnitScope_Input,
                               0,
                               &input,
                               sizeof(input));
    if (err) {
        log_error(LOG_DEFAULT,
                  "sound (coreaudio_init): error setting render callback");
        return -1;
    }

    /*
     * For accuracy, we want to convert directly from the emulator output
     * to the format used by the audio hardware, in a single step.
     */

    /* Get hardware output properties */
    size = sizeof(AudioStreamBasicDescription);
    err = AudioUnitGetProperty(outputUnit,
                               kAudioUnitProperty_StreamFormat,
                               kAudioUnitScope_Output,
                               0,
                               &out,
                               &size);
    if (err) {
        log_error(LOG_DEFAULT, "sound (coreaudio_init): error getting default input format");
        return -1;
    }

    /* Tell the AudioUnit that we'll give it samples in the same format */
    err = AudioUnitSetProperty(outputUnit,
                               kAudioUnitProperty_StreamFormat,
                               kAudioUnitScope_Input,
                               0,
                               &out,
                               size);
    if (err) {
        log_error(LOG_DEFAULT, "sound (coreaudio_init): error setting desired sample rate");
    }

    /* Get the final format that we'll need to use - the above may have failed */
    err = AudioUnitGetProperty(outputUnit,
                               kAudioUnitProperty_StreamFormat,
                               kAudioUnitScope_Input,
                               0,
                               &out,
                               &size);
    if (err) {
        log_error(LOG_DEFAULT, "sound (coreaudio_init): error getting final output format");
        return -1;
    }

    /* Determine the range of supported buffer sizes */
    AudioObjectPropertyAddress frame_size_range_address = {
        kAudioDevicePropertyBufferFrameSizeRange,
        kAudioObjectPropertyScopeOutput,
        kAudioObjectPropertyElementMaster
    };
    AudioValueRange range = {0, 0};
    size = sizeof(AudioValueRange);

    err = AudioObjectGetPropertyData(device, &frame_size_range_address, 0, NULL, &size, &range);
    if (err || range.mMaximum < 1) {
        log_warning(LOG_DEFAULT, "sound (coreaudio_init): error getting kAudioDevicePropertyBufferFrameSizeRange");
        range.mMinimum = 0;
        range.mMaximum = MOST_FRAMES;
    }

    /* Limit the buffer size to the supported range */
    size = fragment;
    if (size < (UInt32)range.mMinimum) {
        size = (UInt32)range.mMinimum;
    } else if (size > (UInt32)range.mMaximum) {
        size = (UInt32)range.mMaximum;
    }

    log_message(LOG_DEFAULT, "sound (coreaudio_init): audio frame buffer size in samples min: %f max: %f fragment size: %u, chosen: %u", range.mMinimum, range.mMaximum, fragment, (unsigned int)size);

    /* set the buffer size */
    AudioObjectPropertyAddress buffer_size_address = {
        kAudioDevicePropertyBufferFrameSize,
        kAudioObjectPropertyScopeGlobal,
        kAudioObjectPropertyElementMaster
    };

    err = AudioObjectSetPropertyData(device, &buffer_size_address, 0, NULL, sizeof(UInt32), &size);
    if (err) {
        log_warning(LOG_DEFAULT, "sound (coreaudio_init): error setting buffer size to %u", (unsigned int)size);
    }

    /* A device needn't do as it's told: Bluetooth and others may ask for more at once. With a
     * smaller limit they would get an error each time and never any sound. */
    frames = size;
    size = sizeof(frames);
    err = AudioObjectGetPropertyData(device, &buffer_size_address, 0, NULL, &size, &frames);
    if (err) {
        frames = fragment;
    }
    log_message(LOG_DEFAULT, "sound (coreaudio_init): the device takes %u frames at once, %dHz",
                (unsigned int)frames, (int)out.mSampleRate);
    needed = out.mSampleRate > 0 ? frames * in->mSampleRate / out.mSampleRate : frames;
    atomic_store(&least_count, needed > fragment ? (int)(needed / fragment) + 2 : 0);

    size = frames > MOST_FRAMES ? frames : MOST_FRAMES;
    err = AudioUnitSetProperty(outputUnit, kAudioUnitProperty_MaximumFramesPerSlice, kAudioUnitScope_Global, 0, &size, sizeof(size));
    if (err) {
        log_warning(LOG_DEFAULT, "sound (coreaudio_init): error setting max frames per slice to %u", (unsigned int)size);
    }

    /* open converter */
    err = converter_open(in, &out);
    if (err) {
        log_error(LOG_DEFAULT, "sound (coreaudio_init): error initializing audio converter");
        return -1;
    }

    return 0;
}

static int audio_start(void)
{
    OSStatus err;

    /* Init unit */
    err = AudioUnitInitialize(outputUnit);
    if (err) {
        log_error(LOG_DEFAULT,
                  "sound (coreaudio_start): error initializing audio unit");
        return -1;
    }

    err = AudioOutputUnitStart(outputUnit);
    if (err) {
        log_error(LOG_DEFAULT, "sound (coreaudio_start): failed to start audio device");
        return -1;
    }

    log_message(LOG_DEFAULT, "sound (coreaudio_start): Started");
    return 0;
}

static int audio_stop(void)
{
    OSStatus err;

    err = AudioOutputUnitStop(outputUnit);
    if (err) {
        log_error(LOG_DEFAULT, "sound (audio_stop): error uninitializing audio unit");
        return -1;
    }

    err = AudioUnitUninitialize(outputUnit);
    if (err) {
        log_error(LOG_DEFAULT, "sound (audio_stop): error uninitializing audio unit");
        return -1;
    }

    return 0;
}

static void audio_close(void)
{
    OSStatus err;

    if (outputUnit) {
        audio_stop();

        log_message(LOG_DEFAULT, "AudioComponentInstanceDispose");
        err = AudioComponentInstanceDispose(outputUnit);
        if (err) {
            log_error(LOG_DEFAULT, "sound (audio_close): error disposing of audio unit");
        }

        outputUnit = NULL;
    }

    converter_close();
    lib_free(copybuffer);
    copybuffer = NULL;
    copybuffer_size_bytes = 0;
}

/* ----- Device thread ---------------------------------------------------- */

static OSStatus devices_changed(AudioObjectID object, UInt32 count,
                                const AudioObjectPropertyAddress *addresses, void *unused)
{
    pthread_mutex_lock(&device_lock);
    wanted.check = 1;
    wake_device_thread();
    pthread_mutex_unlock(&device_lock);
    return noErr;
}

/* Is another device to be used now, or has the one in use gone? */
static int device_is_outdated(const char *name)
{
    AudioObjectPropertyAddress address = {
        kAudioDevicePropertyDeviceIsAlive, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMaster
    };
    AudioDeviceID now;
    UInt32 alive = 0, size = sizeof alive;

    if (determine_output_device_id(name, &now, 1)) {
        return 0;       /* there's none at all, or not yet */
    }
    return now != device
           || AudioObjectGetPropertyData(device, &address, 0, NULL, &size, &alive) != noErr || !alive;
}

static void *device_thread(void *unused)
{
    AudioObjectPropertyAddress address = {
        kAudioHardwarePropertyRunLoop, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMaster
    };
    CFRunLoopRef no_run_loop = NULL;
    AudioStreamBasicDescription in;
    unsigned int order, generation, frames, open_generation = 0;
    int open, running, sleep, check, reopen;
    int is_open = 0, is_running = 0, is_sleep = 0;
    char *name;

    /* Core Audio shall not need the main thread, it may be busy with the emulation */
    AudioObjectSetPropertyData(kAudioObjectSystemObject, &address, 0, NULL, sizeof no_run_loop, &no_run_loop);
    address.mSelector = kAudioHardwarePropertyDefaultOutputDevice;
    AudioObjectAddPropertyListener(kAudioObjectSystemObject, &address, devices_changed, NULL);
    address.mSelector = kAudioHardwarePropertyDevices;
    AudioObjectAddPropertyListener(kAudioObjectSystemObject, &address, devices_changed, NULL);

    while (1) {
        pthread_mutex_lock(&device_lock);
        while (orders_done == orders) {
            pthread_cond_wait(&device_cond, &device_lock);
        }
        order = orders;
        open = wanted.open;
        running = wanted.running;
        sleep = wanted.sleep;
        check = wanted.check;
        reopen = wanted.reopen;
        wanted.check = wanted.reopen = 0;
        generation = wanted.generation;
        in = wanted.in;
        frames = wanted.frames;
        name = wanted.name ? lib_strdup(wanted.name) : NULL;
        pthread_mutex_unlock(&device_lock);

        if (check && open && !reopen) {
            /* several changes come one after the other when headphones are connected */
            usleep(200000);
            reopen = !is_open || device_is_outdated(name);
            if (reopen) {
                log_message(LOG_DEFAULT, "sound (coreaudio): the output device has changed");
            }
        }
        if (is_open && (!open || reopen || generation != open_generation)) {
            audio_close();
            is_open = is_running = 0;
        }
        if (open && !is_open && (reopen || generation != open_generation)) {
            open_generation = generation;
            device_channels = in.mChannelsPerFrame;
            os_unfair_lock_lock(&ring_lock);
            device_generation = generation;
            os_unfair_lock_unlock(&ring_lock);
            if (audio_open(&in, name, frames) == 0) {
                is_open = 1;
            } else {
                audio_close();
            }
#ifdef VICE_COCOA_UI
            atomic_store(&fade_wanted, 1);
#endif
        }
        if (is_open && running && !is_running) {
            is_running = 1;
            if (audio_start() < 0) {
                log_error(LOG_DEFAULT, "sound (coreaudio_init): could not start audio");
            }
        } else if (is_open && !running && is_running) {
            is_running = 0;
            if (audio_stop() < 0) {
                log_error(LOG_DEFAULT, "sound (coreaudio_init): could not stop audio");
            }
        }
        if (sleep != is_sleep) {
            UInt32 value = sleep ? 1 : 0;

            is_sleep = sleep;
            address.mSelector = kAudioHardwarePropertySleepingIsAllowed;
            AudioObjectSetPropertyData(kAudioObjectSystemObject, &address, 0, NULL, sizeof value, &value);
        }
        lib_free(name);

        pthread_mutex_lock(&device_lock);
        orders_done = order;
        pthread_cond_broadcast(&device_cond);
        pthread_mutex_unlock(&device_lock);
    }
    return NULL;
}

/* ----- The clock instead of a device that takes no sound ------------------- */

#define STALLED_MS      150
#define RETRY_MS        4000
#define RETRIES         3

static tick_t last_render, clock_from, last_try;
static unsigned int renders_seen;
static int by_clock = 0, retries = 0;

static void pace_start(void)
{
    last_render = tick_now();
    renders_seen = atomic_load(&renders);
    by_clock = 0;
}

static void pace(void)
{
    const tick_t second = tick_per_second();
    const unsigned int rate = frames_in_fragment ? wanted_rate / frames_in_fragment : 0;
    unsigned int now_seen = atomic_load(&renders);
    tick_t now = tick_now();
    uint64_t due;

    if (!connected || rate == 0) {
        return;
    }
    if (now_seen != renders_seen) {
        renders_seen = now_seen;
        last_render = now;
        if (by_clock) {
            log_message(LOG_DEFAULT, "sound (coreaudio): the device plays");
        }
        by_clock = retries = 0;
        return;
    }
    if (!by_clock) {
        if ((tick_t)(now - last_render) < second / 1000 * STALLED_MS) {
            return;
        }
        by_clock = 1;
        clock_from = last_try = now;
        log_message(LOG_DEFAULT, "sound (coreaudio): the device takes no sound, going on without it");
    }
    due = (uint64_t)(tick_t)(now - clock_from) * rate / second;
    if (due > 0) {
        clock_from += (tick_t)(due * second / rate);
        os_unfair_lock_lock(&ring_lock);
        while (due > 0 && fragments_in_queue > 0) {
            read_position = (read_position + 1) % RING_COUNT;
            frames_left_in_fragment = frames_in_fragment;
            atomic_fetch_sub(&fragments_in_queue, 1);
            due--;
        }
        os_unfair_lock_unlock(&ring_lock);
    }
    if (retries < RETRIES && (tick_t)(now - last_try) > second / 1000 * RETRY_MS) {
        last_try = now;
        retries++;
        pthread_mutex_lock(&device_lock);
        if (orders_done == orders) {
            wanted.reopen = 1;
            wake_device_thread();
        }
        pthread_mutex_unlock(&device_lock);
    }
}

/* ---------- coreaudio VICE API ------------------------------------------ */

static int coreaudio_resume(void);

static int coreaudio_init(const char *param, int *speed,
                          int *fragsize, int *fragnr, int *channels)
{
    AudioStreamBasicDescription in;

    /* store fragment parameters */
    wanted_rate = (unsigned int)*speed;
    fragment_count = *fragnr;
    frames_in_fragment = *fragsize;
    in_channels = *channels;

    /* the size of a fragment in bytes and SWORDs */
    swords_in_fragment = frames_in_fragment * in_channels;
    bytes_in_fragment = swords_in_fragment * sizeof(int16_t);

    /* allocate sound buffers */
#ifdef VICE_COCOA_UI
    fragments_per_second = (unsigned int)*speed / frames_in_fragment;
    reserve_count = fragments_per_second * RESERVE_MS / 1000 + 1;
    atomic_store(&fade_wanted, 1);
#endif
    ringbuffer = lib_calloc(RING_COUNT, bytes_in_fragment);

    /* define desired input format */
    in.mChannelsPerFrame = *channels;
    in.mSampleRate = (float)*speed;
    in.mFormatID = kAudioFormatLinearPCM;
    in.mFormatFlags = kAudioFormatFlagIsSignedInteger;
    in.mBytesPerFrame = sizeof(int16_t) * *channels;
    in.mBytesPerPacket = in.mBytesPerFrame;
    in.mFramesPerPacket = 1;
    in.mBitsPerChannel = 8 * sizeof(int16_t);
    in.mReserved = 0;

    /* the device is opened by its thread, and there's a clock until it plays */
    retries = 0;
    atomic_store(&least_count, 0);
    pthread_mutex_lock(&device_lock);
    wanted.open = 1;
    wanted.in = in;
    wanted.frames = frames_in_fragment;
    wanted.generation++;
    lib_free(wanted.name);
    wanted.name = param && *param ? lib_strdup(param) : NULL;
    os_unfair_lock_lock(&ring_lock);
    ring_generation = wanted.generation;
    os_unfair_lock_unlock(&ring_lock);
    pthread_mutex_unlock(&device_lock);

    return coreaudio_resume();
}

static int coreaudio_write(int16_t *pbuf, size_t nr)
{
    int i;
    size_t count;

    /* number of fragments */
    count = nr / swords_in_fragment;

    for (i = 0; i < count; i++)
    {
        if (fragments_in_queue == RING_COUNT) {
            log_warning(LOG_DEFAULT, "sound (coreaudio): buffer overrun");
            return 0;
        }

        memcpy((int16_t *)ringbuffer + (swords_in_fragment * write_position),
               pbuf + (i * swords_in_fragment),
               bytes_in_fragment);

        write_position = (write_position + 1) % RING_COUNT;

        atomic_fetch_add(&fragments_in_queue, 1);
    }

    /* coreaudio_buffer_stats(false); */

    return 0;
}

static int coreaudio_bufferspace(void)
{
    pace();
#ifdef VICE_COCOA_UI
    int room = ROOM_COUNT - fragments_in_queue;

    return room > 0 ? room * (int)frames_in_fragment : 0;
#else
    return (fragment_count - fragments_in_queue) * frames_in_fragment;
#endif
}

/* the callback doesn't use the buffer any more after this */
static void disconnect(void)
{
#ifdef VICE_COCOA_UI
    playing = 0;
#endif
    os_unfair_lock_lock(&ring_lock);
    connected = 0;
    os_unfair_lock_unlock(&ring_lock);
}

static void coreaudio_close(void)
{
    struct timeval now;
    struct timespec until;
    unsigned int order;

    disconnect();
    lib_free((void *)ringbuffer);
    ringbuffer = NULL;

    pthread_mutex_lock(&device_lock);
    wanted.open = wanted.running = 0;
    wake_device_thread();
    order = orders;
    /* normally it's stopped after this, but it isn't waited for longer */
    gettimeofday(&now, NULL);
    until.tv_sec = now.tv_sec + (now.tv_usec >= 500000);
    until.tv_nsec = (now.tv_usec + 500000) % 1000000 * 1000;
    while ((int)(orders_done - order) < 0) {
        if (pthread_cond_timedwait(&device_cond, &device_lock, &until) != 0) {
            break;
        }
    }
    pthread_mutex_unlock(&device_lock);
}

static int coreaudio_suspend(void)
{
    disconnect();
    pthread_mutex_lock(&device_lock);
    wanted.running = 0;
    wake_device_thread();
    pthread_mutex_unlock(&device_lock);
    return 0;
}

static int coreaudio_resume(void)
{
    /* reset buffers before resume */
    os_unfair_lock_lock(&ring_lock);
    read_position = 0;
    write_position = 0;
    fragments_in_queue = 0;
    frames_left_in_fragment = frames_in_fragment;
    connected = 1;
    os_unfair_lock_unlock(&ring_lock);
    pace_start();

    pthread_mutex_lock(&device_lock);
    wanted.running = 1;
    wake_device_thread();
    pthread_mutex_unlock(&device_lock);
#ifdef VICE_COCOA_UI
    playing = 1;
#endif
    return 0;
}

static const sound_device_t coreaudio_device =
{
    "coreaudio",
    coreaudio_init,
    coreaudio_write,
    NULL,
    NULL,
    coreaudio_bufferspace,
    coreaudio_close,
    coreaudio_suspend,
    coreaudio_resume,
    1,
    2,
    true
};

int sound_init_coreaudio_device(void)
{
    return sound_register_device(&coreaudio_device);
}

#endif /* USE_COREAUDIO_SUPPORT */
