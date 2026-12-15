// A class pointer reaching a class value is refused (#1530): the value came
// out zero-filled. Keep the pointer, or copy the object (*p or p.clone()).
// xtc: error "'Range*' does not convert to the class value 'Range'"
#import "Foundation.xc"
i32 main(void)
    {
    Range* p = new Range();
    Range r = new Range();
    r = p;
    return (i32)r.len;
    }
