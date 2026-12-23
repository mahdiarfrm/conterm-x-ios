//
//  Conterm-Bridging-Header.h
//
//  libghostty and libssh2 are both plain C. Rather than wrap either in a
//  Swift package, the app imports their headers directly — the same thing
//  Conterm does on macOS with GhosttyKit's module map, minus the module.
//
//  ghostty.h here is the *patched* one: it declares
//  `ghostty_surface_write_output` and the external-termio callbacks, which
//  upstream libghostty does not have. See patches/ghostty/.
//

#import <ghostty.h>
#import <libssh2.h>

// Conterm X's own machine on the user's tailnet, made by build-tailnet.sh in
// conterm-x. A connection is a descriptor: a line of JSON, then its answer.
extern int cxnet_start(const char *dir, const char *hostname, const char *control_url);
extern int cxnet_connect(void);
extern void cxnet_stop(void);
// A connection to a paired computer, described in JSON. See Tailnet/pair there.
extern int cxpair_open(const char *request);
