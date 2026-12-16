// sspar.xc — sslib.xc's library built with Par.xc first (stdstate.sh, #1649):
// its standard-library state is then bound to libRuntime's, which provides
// Par.xc, and the files it is built with beyond libRuntime's (RunLoop.xc,
// NotificationCenter.xc and the rest) are its own state, which its clients
// bind to.
#import "Par.xc"
#import "sslib.xc"
