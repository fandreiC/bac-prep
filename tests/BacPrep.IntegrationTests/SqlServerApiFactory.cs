using BacPrep.Modules.Content;
using Microsoft.AspNetCore.Hosting;
using Microsoft.AspNetCore.Mvc.Testing;
using Microsoft.Data.SqlClient;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.DependencyInjection;
using Testcontainers.MsSql;

namespace BacPrep.IntegrationTests;

/// <summary>
/// Hosts the API against a real SQL Server that runs in Docker (Testcontainers).
/// One container is started for all tests in <see cref="SqlServerTestGroup"/>,
/// and the EF Core migrations are applied once before the first test.
/// </summary>
public sealed class SqlServerApiFactory : WebApplicationFactory<Program>, IAsyncLifetime
{
    private const string SqlServerImage = "mcr.microsoft.com/mssql/server:2022-latest";
    private const string DatabaseName = "BacPrep";

    private readonly MsSqlContainer _sqlServer = new MsSqlBuilder(SqlServerImage).Build();

    private string _connectionString = string.Empty;

    public async Task InitializeAsync()
    {
        await _sqlServer.StartAsync();

        // The container's connection string points at "master"; use our own database.
        _connectionString = new SqlConnectionStringBuilder(_sqlServer.GetConnectionString())
        {
            InitialCatalog = DatabaseName
        }.ConnectionString;

        // Same rule as production: migrations are applied explicitly, never at app startup.
        // MigrateAsync also creates the database.
        using var scope = Services.CreateScope();
        var db = scope.ServiceProvider.GetRequiredService<ContentDbContext>();
        await db.Database.MigrateAsync();
    }

    protected override void ConfigureWebHost(IWebHostBuilder builder)
    {
        ArgumentNullException.ThrowIfNull(builder);
        builder.UseEnvironment("Testing");
        builder.UseSetting("ConnectionStrings:BacPrep", _connectionString);
    }

    public override async ValueTask DisposeAsync()
    {
        await base.DisposeAsync();
        await _sqlServer.DisposeAsync();
        GC.SuppressFinalize(this);
    }

    Task IAsyncLifetime.DisposeAsync() => DisposeAsync().AsTask();
}
