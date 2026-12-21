using FinCore.Tests.Integration;

namespace FinCore.Tests.TestInfrastructure;

public sealed class SqlServerSafetyTests
{
    [Fact]
    public void SqlServerTests_NeverSilentlySkipWhenConfigurationIsMissing()
    {
        Assert.Null(new SqlServerFactAttribute().Skip);
    }

    [Theory]
    [InlineData(null, null, null)]
    [InlineData("development", "1433", "not-a-disposable-password")]
    [InlineData("00000000000000000000000000000001", "1433;Server=production", "01234567890123456789012345678901")]
    [InlineData("00000000000000000000000000000001", "0", "01234567890123456789012345678901")]
    [InlineData("00000000000000000000000000000001", "65536", "01234567890123456789012345678901")]
    [InlineData("00000000000000000000000000000001", "1433", "weak")]
    public void InvalidConfiguration_IsRejectedBeforeConnecting(string? runId, string? port, string? password)
    {
        Assert.Throws<InvalidOperationException>(() =>
            SqlServerTestDatabase.CreateConnectionStringBuilder(runId, port, password));
    }

    [Fact]
    public void Connection_IsLoopbackOnlyWithUniqueDatabaseAndDisposableCredentials()
    {
        var runId = Guid.NewGuid().ToString("N");
        var password = "Disposable!" + Guid.NewGuid().ToString("N");
        var first = SqlServerTestDatabase.CreateConnectionStringBuilder(runId, "49152", password);
        var second = SqlServerTestDatabase.CreateConnectionStringBuilder(runId, "49152", password);

        Assert.Equal("tcp:127.0.0.1,49152", first.DataSource);
        Assert.StartsWith($"FinCore_Test_{runId}_", first.InitialCatalog);
        Assert.NotEqual(first.InitialCatalog, second.InitialCatalog);
        Assert.Equal("sa", first.UserID);
        Assert.Equal(password, first.Password);
        Assert.False(first.IntegratedSecurity);
        Assert.False(first.Pooling);
        Assert.True(first.TrustServerCertificate);
        Assert.Equal("True", first.Encrypt.ToString());
        Assert.Empty(first.AttachDBFilename);
    }
}
