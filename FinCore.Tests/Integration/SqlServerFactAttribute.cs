namespace FinCore.Tests.Integration;

public sealed class SqlServerFactAttribute : FactAttribute
{
    // Missing disposable infrastructure must fail the test, never skip it.
}
