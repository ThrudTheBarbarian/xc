//xtc-warn: copy of Box runs no init(); dealloc() will run for both. Implement Copying to control the copy
// A class with only scalar and object fields, an init() and a dealloc(), and
// no Copying, is copied field by field, with a warning. A class with neither
// (Point) is copied in silence, and so is a tensor.
#import "Stdio.xc"
#import "String.xc"

i32 live;

class Box
    {
    i32 n;
    String* s;
    void init(void) { live = live + 1; }
    void dealloc(void) { live = live - 1; }
    }

class Point
    {
    f32 x;
    f32 y;
    }

i32 main(void)
    {
    Box a;
    a.n = 2;
    Box c = a;
    Point p;
    p.x = 1.0;
    Point q = p;
    tensor<f32, 1> t = new tensor<f32, 1>(4);
    tensor<f32, 1> u = t;
    u[1] = 2.0;
    Stdio.printf("%d %d %f %f\n", c.n, live, q.x, t[1]);
    return 0;
    }
