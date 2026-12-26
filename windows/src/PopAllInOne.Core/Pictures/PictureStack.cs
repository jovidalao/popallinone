namespace PopAllInOne;

/// The screenshots that were not closed yet. The newest is shown first, the others wait behind it.
public sealed class PictureStack
{
    public const int Most = 30;

    private readonly List<Capture> items = [];
    public int Index { get; private set; }
    public int Count => items.Count;
    public Capture? Current => Index < items.Count ? items[Index] : null;
    public Capture? Find(Guid id) => items.Find(i => i.Id == id);

    /// Puts it on top. Returns the oldest one if that had to go.
    public Capture? Add(Capture item)
    {
        items.RemoveAll(i => i.Id == item.Id);
        items.Insert(0, item);
        Index = 0;
        if (items.Count <= Most) return null;
        var oldest = items[^1];
        items.RemoveAt(items.Count - 1);
        return oldest;
    }

    public bool Step(int by)
    {
        if (Index + by < 0 || Index + by >= items.Count) return false;
        Index += by;
        return true;
    }

    public void Select(Guid id) { if (items.FindIndex(i => i.Id == id) is >= 0 and var at) Index = at; }

    public void Close(Guid id)
    {
        var at = items.FindIndex(i => i.Id == id);
        if (at < 0) return;
        items.RemoveAt(at);
        if (at < Index) Index--;
        Index = Math.Clamp(Index, 0, Math.Max(0, items.Count - 1));
    }

    /// True when the one that is shown was among them.
    public bool Edit(Predicate<Capture> which, Func<Capture, Capture> edit)
    {
        var isCurrent = false;
        for (var i = 0; i < items.Count; i++)
            if (which(items[i])) { items[i] = edit(items[i]); isCurrent |= i == Index; }
        return isCurrent;
    }

    public void Clear() { items.Clear(); Index = 0; }
}
