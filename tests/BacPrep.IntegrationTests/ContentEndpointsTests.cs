using System.Net;
using System.Net.Http.Json;
using System.Text.Json;
using System.Text.Json.Serialization;
using BacPrep.Modules.Content;

namespace BacPrep.IntegrationTests;

/// <summary>
/// Calls the Content endpoints over HTTP against the seeded database
/// (Math, Mate-Info, summer 2026, variant 3). Id 999 never exists.
/// </summary>
[Collection(SqlServerTestGroup.Name)]
public sealed class ContentEndpointsTests(SqlServerApiFactory factory)
{
    private const int MathDisciplineId = 1;

    // Same settings as the API: camelCase names, enums as strings.
    private static readonly JsonSerializerOptions JsonOptions = new(JsonSerializerDefaults.Web)
    {
        Converters = { new JsonStringEnumConverter() }
    };

    [Fact]
    public async Task HealthIsHealthyWhenTheDatabaseIsReachable()
    {
        using var client = factory.CreateClient();

        var status = await client.GetStringAsync(new Uri("/health", UriKind.Relative));

        Assert.Equal("Healthy", status);
    }

    [Fact]
    public async Task DisciplinesReturnsTheThreeSeededDisciplines()
    {
        using var client = factory.CreateClient();

        var disciplines = await client.GetFromJsonAsync<List<DisciplineDto>>(
            new Uri("/disciplines", UriKind.Relative), JsonOptions);

        Assert.NotNull(disciplines);
        Assert.Equal(3, disciplines.Count);
        Assert.Contains(disciplines, d => d.Id == MathDisciplineId && d.Name == "Matematică");
    }

    [Fact]
    public async Task SyllabiReturnsTheFourMathProfiles()
    {
        using var client = factory.CreateClient();

        var syllabi = await client.GetFromJsonAsync<List<SyllabusDto>>(
            new Uri("/disciplines/1/syllabi", UriKind.Relative), JsonOptions);

        Assert.NotNull(syllabi);
        Assert.Equal(4, syllabi.Count);
        Assert.All(syllabi, s => Assert.Equal(MathDisciplineId, s.DisciplineId));
    }

    [Fact]
    public async Task SyllabiReturnsNotFoundForAnUnknownDiscipline()
    {
        using var client = factory.CreateClient();

        using var response = await client.GetAsync(
            new Uri("/disciplines/999/syllabi", UriKind.Relative));

        Assert.Equal(HttpStatusCode.NotFound, response.StatusCode);
    }

    [Fact]
    public async Task TestsReturnsTheSeededSummer2026Paper()
    {
        using var client = factory.CreateClient();

        var tests = await client.GetFromJsonAsync<List<TestSummaryDto>>(
            new Uri("/syllabi/1/tests", UriKind.Relative), JsonOptions);

        Assert.NotNull(tests);
        var test = Assert.Single(tests);
        Assert.Equal(2026, test.Year);
        Assert.Equal(SessionType.Summer, test.Session);
        Assert.Equal(3, test.Variant);
    }

    [Fact]
    public async Task TestDetailsHaveThreeSectionsWorth90Points()
    {
        using var client = factory.CreateClient();

        var test = await client.GetFromJsonAsync<TestDetailsDto>(
            new Uri("/tests/1", UriKind.Relative), JsonOptions);

        Assert.NotNull(test);
        Assert.Equal(3, test.Sections.Count);
        Assert.Equal(90, test.Sections.Sum(s => s.MaxPoints));
        Assert.Equal(18, test.Sections.Sum(s => s.Exercises.Count));
        Assert.All(test.Sections, s => Assert.Equal(s.MaxPoints, s.Exercises.Sum(e => e.MaxPoints)));
    }

    [Fact]
    public async Task TestDetailsNeverExposeTheAnswerKey()
    {
        using var client = factory.CreateClient();

        var json = await client.GetStringAsync(new Uri("/tests/1", UriKind.Relative));

        Assert.DoesNotContain("answerKey", json, StringComparison.OrdinalIgnoreCase);
    }

    [Fact]
    public async Task TestDetailsReturnsNotFoundForAnUnknownTest()
    {
        using var client = factory.CreateClient();

        using var response = await client.GetAsync(new Uri("/tests/999", UriKind.Relative));

        Assert.Equal(HttpStatusCode.NotFound, response.StatusCode);
    }
}
