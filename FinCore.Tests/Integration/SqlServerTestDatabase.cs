using Microsoft.Data.SqlClient;

namespace FinCore.Tests.Integration;

internal static class SqlServerTestDatabase
{
    public static SqlConnectionStringBuilder CreateConnectionStringBuilder()
    {
        // Never consume application configuration or a caller-supplied connection string.
        if (!string.IsNullOrEmpty(Environment.GetEnvironmentVariable("FINCORE_TEST_SQLSERVER")))
            throw new InvalidOperationException("Remove FINCORE_TEST_SQLSERVER and use scripts/Test-Integration.ps1.");

        return CreateConnectionStringBuilder(
            Environment.GetEnvironmentVariable("FINCORE_TEST_SQLSERVER_RUN_ID"),
            Environment.GetEnvironmentVariable("FINCORE_TEST_SQLSERVER_PORT"),
            Environment.GetEnvironmentVariable("FINCORE_TEST_SQLSERVER_PASSWORD"));
    }

    internal static SqlConnectionStringBuilder CreateConnectionStringBuilder(
        string? runId, string? port, string? password)
    {
        if (!Guid.TryParseExact(runId, "N", out var id) ||
            !int.TryParse(port, out var portNumber) || portNumber is < 1024 or > 65535 ||
            string.IsNullOrWhiteSpace(password) || password.Length < 32)
            throw new InvalidOperationException("Disposable SQL Server configuration is missing or invalid. Use scripts/Test-Integration.ps1.");

        return new SqlConnectionStringBuilder
        {
            DataSource = $"tcp:127.0.0.1,{portNumber}",
            InitialCatalog = $"FinCore_Test_{id:N}_{Guid.NewGuid():N}",
            UserID = "sa",
            Password = password,
            IntegratedSecurity = false,
            Encrypt = true,
            TrustServerCertificate = true,
            Pooling = false,
            ConnectTimeout = 5,
            ApplicationName = $"FinCore.DisposableTests.{id:N}"
        };
    }
}
