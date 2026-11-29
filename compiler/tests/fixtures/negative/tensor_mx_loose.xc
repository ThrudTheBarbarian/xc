// An mx format is tensor storage, not a type of its own.
// xtc: error "block-scaled formats are tensor storage; use tensor<mx<f4, 16>, R>"
#import "Stdio.xc"
i32 main(void)
{
    mx<f4, 16> x;
    return 0;
}
