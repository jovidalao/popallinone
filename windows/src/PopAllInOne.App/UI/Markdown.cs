using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Documents;
using System.Windows.Input;
using System.Windows.Media;
using Markdig;
using Markdig.Extensions.EmphasisExtras;
using Markdig.Extensions.TaskLists;
using Markdig.Syntax;
using Markdig.Syntax.Inlines;
using Doc = System.Windows.Documents;
using MdInline = Markdig.Syntax.Inlines.Inline;
using MdTable = Markdig.Extensions.Tables.Table;
using MdRow = Markdig.Extensions.Tables.TableRow;

namespace PopAllInOne.App;

/// An answer with its headings, lists, tables and code, to read and to select from. While the text still grows, only the part that changed is built again.
internal sealed class MarkdownView : RichTextBox
{
    private static readonly MarkdownPipeline Pipeline = new MarkdownPipelineBuilder().UsePipeTables().UseEmphasisExtras(EmphasisExtraOptions.Strikethrough).UseAutoLinks().UseTaskLists().DisableHtml().Build();
    /// The source of each block on show.
    private readonly List<string> shown = [];
    private readonly double size;
    private string text = "";

    public MarkdownView(double size = 13)
    {
        this.size = size;
        Style = (Style)Application.Current.FindResource("Bare");
        // Links and buttons inside work, but nothing can be typed.
        (IsReadOnly, IsDocumentEnabled, IsUndoEnabled, AllowDrop, Padding, Margin) = (true, true, false, false, default, new(-2, 0, -2, 0));
        (VerticalScrollBarVisibility, HorizontalScrollBarVisibility) = (ScrollBarVisibility.Disabled, ScrollBarVisibility.Disabled);
        Document = new FlowDocument { PagePadding = new(2, 0, 2, 0), FontFamily = Ui.Font, FontSize = size, LineHeight = Math.Round(size * 1.5), TextAlignment = TextAlignment.Left };
        AutomationProperties.SetName(this, L("Answer", "回答"));
    }

    public string Text
    {
        get => text;
        set
        {
            if (value == text) return;
            text = value;
            var parsed = Markdown.Parse(value, Pipeline);
            var at = 0;
            foreach (var block in parsed)
            {
                if (block is LinkReferenceDefinitionGroup) continue;
                var source = value[Math.Max(0, block.Span.Start)..Math.Min(value.Length, block.Span.End + 1)];
                if (at < shown.Count && shown[at] == source) { at++; continue; }
                Cut(at);
                Document.Blocks.Add(Of(block).With(b => { if (at == 0) b.Margin = new(b.Margin.Left, 0, b.Margin.Right, b.Margin.Bottom); }));
                shown.Add(source);
                at++;
            }
            Cut(at);
        }
    }

    private void Cut(int from)
    {
        while (shown.Count > from) { shown.RemoveAt(shown.Count - 1); Document.Blocks.Remove(Document.Blocks.LastBlock); }
    }

    /// What it is in is scrolled, not this text by itself.
    protected override void OnPreviewMouseWheel(MouseWheelEventArgs e)
    {
        e.Handled = true;
        (VisualTreeHelper.GetParent(this) as UIElement)?.RaiseEvent(new MouseWheelEventArgs(e.MouseDevice, e.Timestamp, e.Delta) { RoutedEvent = MouseWheelEvent, Source = this });
    }

    // MARK: Blocks

    private Doc.Block Of(Markdig.Syntax.Block block)
    {
        switch (block)
        {
            case HeadingBlock h:
                return Prose(h).With(p => (p.FontSize, p.FontWeight, p.LineHeight, p.Margin) = (size + h.Level switch { 1 => 4, 2 => 2, 3 => 1, _ => 0 }, FontWeights.SemiBold, double.NaN, new(0, 12, 0, 4)));
            case CodeBlock c:
                return new BlockUIContainer(Code((c as FencedCodeBlock)?.Info ?? "", c.Lines.ToString())) { Margin = new(0, 8, 0, 4) };
            case ThematicBreakBlock:
                return new BlockUIContainer(Ui.Line()) { Margin = new(0, 10, 0, 6) };
            case ListBlock l:
                var list = new Doc.List { MarkerStyle = l.IsOrdered ? TextMarkerStyle.Decimal : TextMarkerStyle.Disc, Padding = new(l.IsOrdered ? 24 : 18, 0, 0, 0), Margin = new(0, 6, 0, 0), MarkerOffset = 6 };
                if (l.IsOrdered && int.TryParse(l.OrderedStart, out var start) && start > 0) list.StartIndex = start;
                foreach (var item in l.OfType<ListItemBlock>())
                {
                    var one = new ListItem();
                    Fill(one.Blocks, item);
                    if (item.Descendants<TaskList>().Any()) list.MarkerStyle = TextMarkerStyle.None;
                    list.ListItems.Add(one);
                }
                return list;
            case QuoteBlock q:
                var quote = new Section { BorderThickness = new(3, 0, 0, 0), Padding = new(10, 0, 0, 0), Margin = new(0, 8, 0, 4) };
                quote.SetResourceReference(Doc.Block.BorderBrushProperty, Theme.Edge);
                quote.SetResourceReference(TextElement.ForegroundProperty, Theme.Secondary);
                Fill(quote.Blocks, q);
                return quote;
            case MdTable t: return Of(t);
            case LeafBlock leaf: return Prose(leaf);
            case ContainerBlock container:
                var section = new Section();
                Fill(section.Blocks, container);
                return section;
            default: return new Paragraph();
        }
    }

    private void Fill(BlockCollection into, ContainerBlock from)
    {
        foreach (var child in from) into.Add(Of(child).With(b => { if (into.Count == 0) b.Margin = new(b.Margin.Left, 0, b.Margin.Right, b.Margin.Bottom); else if (b is Paragraph && b.Margin.Top == 8) b.Margin = new(0, 4, 0, 0); }));
        if (into.Count == 0) into.Add(new Paragraph());
    }

    private Paragraph Prose(LeafBlock leaf)
    {
        var paragraph = new Paragraph { Margin = new(0, 8, 0, 0) };
        if (leaf.Inline is { } inline) Fill(paragraph.Inlines, inline);
        else paragraph.Inlines.Add(new Run(leaf.Lines.ToString()));
        return paragraph;
    }

    private Doc.Table Of(MdTable source)
    {
        var table = new Doc.Table { CellSpacing = 0, Margin = new(0, 8, 0, 4), BorderThickness = new(1, 1, 0, 0) };
        table.SetResourceReference(Doc.Block.BorderBrushProperty, Theme.Hairline);
        var rows = new TableRowGroup();
        foreach (var row in source.OfType<MdRow>())
        {
            var line = new Doc.TableRow { FontWeight = row.IsHeader ? FontWeights.SemiBold : FontWeights.Normal };
            if (row.IsHeader) line.SetResourceReference(TextElement.BackgroundProperty, Theme.Elevated);
            foreach (var cell in row.OfType<Markdig.Extensions.Tables.TableCell>())
            {
                var one = new Doc.TableCell { BorderThickness = new(0, 0, 1, 1), Padding = new(7, 3, 7, 3) };
                one.SetResourceReference(Doc.TableCell.BorderBrushProperty, Theme.Hairline);
                Fill(one.Blocks, cell);
                line.Cells.Add(one);
            }
            rows.Rows.Add(line);
        }
        table.RowGroups.Add(rows);
        return table;
    }

    /// Lines of code stay whole and scroll sideways.
    private static Border Code(string language, string code)
    {
        var words = new TextBox
        {
            Style = (Style)Application.Current.FindResource("Bare"), Text = code, IsReadOnly = true, FontFamily = Ui.Mono, FontSize = 12, TextWrapping = TextWrapping.NoWrap, Padding = new(8, 7, 8, 9),
            HorizontalScrollBarVisibility = ScrollBarVisibility.Auto, VerticalScrollBarVisibility = ScrollBarVisibility.Disabled
        };
        AutomationProperties.SetName(words, L("Code", "代码"));
        var name = language.Split(' ')[0];
        var head = Ui.Spread(8, Ui.Label(name.Length == 0 ? "code" : name, 11, Theme.Secondary, true, false), Parts.Copy(() => code, null, L("Copy Code", "复制代码"), 12, 22)).Pad(10, 3, 5, 3);
        return Ui.Box(Ui.Column(0, head, Ui.Line(), words), Theme.Code, 8, default, Theme.Hairline);
    }

    // MARK: Words

    private void Fill(InlineCollection into, ContainerInline from)
    {
        for (var one = from.FirstChild; one is not null; one = one.NextSibling)
            if (Of(one) is { } inline) into.Add(inline);
    }

    private Doc.Inline? Of(MdInline inline)
    {
        switch (inline)
        {
            case LiteralInline l: return new Run(l.Content.ToString());
            case CodeInline c:
                var code = new Run(c.Content) { FontFamily = Ui.Mono, FontSize = size - 1 };
                code.SetResourceReference(TextElement.BackgroundProperty, Theme.Hover);
                return code;
            case EmphasisInline e:
                var span = new Span();
                if (e.DelimiterChar == '~') span.TextDecorations = TextDecorations.Strikethrough;
                else if (e.DelimiterCount >= 2) span.FontWeight = FontWeights.SemiBold;
                else span.FontStyle = FontStyles.Italic;
                Fill(span.Inlines, e);
                return span;
            case LineBreakInline: return new LineBreak(); // models write one line per thought, so a single break counts too
            case TaskList t: return new Run(t.Checked ? "☑ " : "☐ ");
            case AutolinkInline a: return Link(a.Url, into => into.Add(new Run(a.Url)));
            // A picture is never fetched: its address could carry the conversation to a stranger.
            case LinkInline l: return Link(l.GetDynamicUrl?.Invoke() ?? l.Url, into => { Fill(into, l); if (into.Count == 0) into.Add(new Run(l.Url ?? "")); });
            case HtmlEntityInline h: return new Run(h.Transcoded.ToString());
            case ContainerInline c:
                var group = new Span();
                Fill(group.Inlines, c);
                return group;
            default: return new Run(inline.ToString() ?? "");
        }
    }

    /// Only web pages and mail addresses open. Everything else is shown as text.
    private static Doc.Inline Link(string? url, Action<InlineCollection> fill)
    {
        if (!Uri.TryCreate(url, UriKind.Absolute, out var target) || target.Scheme is not ("http" or "https" or "mailto"))
        {
            var plain = new Span();
            fill(plain.Inlines);
            return plain;
        }
        var link = new Hyperlink { NavigateUri = target, ToolTip = target.AbsoluteUri, Focusable = false };
        link.SetResourceReference(TextElement.ForegroundProperty, Theme.AccentText);
        fill(link.Inlines);
        link.RequestNavigate += (_, e) => { e.Handled = true; Ui.Go(() => { Desktop.Open(e.Uri.AbsoluteUri); return Task.CompletedTask; }); };
        return link;
    }
}
