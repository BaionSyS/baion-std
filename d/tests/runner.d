// Test runner. druntime executes unittest blocks before main when the
// binary is compiled with -unittest. Reaching main means every block
// passed. A build that forgot -unittest used to exit 0 with an empty
// main and hide a broken fixture; that build now fails.

module tests.runner;

int main()
{
    version (unittest)
    {
        return 0;
    }
    else
    {
        import std.stdio : stderr;

        stderr.writeln(
            "baionstd-canon-test: built without -unittest; unittest blocks were not compiled or run");
        return 1;
    }
}
