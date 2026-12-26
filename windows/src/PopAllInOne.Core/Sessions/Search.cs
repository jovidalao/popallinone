namespace PopAllInOne;

/// A search whose results are shown here. A new one always wins over an older one that is still on its way.
public sealed class SearchSession(string query, SearchEngine engine)
{
    private CancellationTokenSource? stop;

    public string Query { get; set { field = value; Selected = null; } } = query;
    public SearchEngine Engine { get; private set; } = engine;
    public SearchAnswer? Answer { get; private set; }
    public string? Error { get; private set; }
    public bool IsPinned { get; set; }
    /// The result that the arrow keys are at.
    public int? Selected { get; private set; }
    public Uri? SelectedLink => Selected is { } i ? Answer?.Hits[i].Link : null;
    public event Action? Changed;

    public void Move(int step)
    {
        if (Answer is not { Hits: { Count: > 0 } hits }) return;
        List<int?> links = [.. Enumerable.Range(0, hits.Count).Where(i => hits[i].Link is not null)];
        if (links.Count == 0) return;
        Selected = step > 0 ? links.Find(i => i > (Selected ?? -1)) ?? links[^1] : links.FindLast(i => i < (Selected ?? hits.Count)) ?? links[0];
        Changed?.Invoke();
    }

    public void Cancel() => stop?.Cancel();

    /// Null when there is nothing to look for.
    public Task? Submit(SearchEngine? other = null, Func<string, SearchEngine, CancellationToken, Task<SearchAnswer>>? search = null)
    {
        if (Query.Trim() is not { Length: > 0 } text) return null;
        Cancel();
        Engine = other ?? Engine;
        (Selected, Answer, Error) = (null, null, null);
        Changed?.Invoke();
        return Ask(text, search ?? SearchService.Search, stop = new());
    }

    private async Task Ask(string text, Func<string, SearchEngine, CancellationToken, Task<SearchAnswer>> search, CancellationTokenSource mine)
    {
        SearchAnswer? answer = null;
        string? error = null;
        try { answer = await search(text, Engine, mine.Token); }
        catch (Exception e) { error = e.Message; }
        if (mine.IsCancellationRequested) return;
        (Answer, Error) = (answer, error);
        Changed?.Invoke();
    }
}
