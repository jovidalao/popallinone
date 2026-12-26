// The part of macOS' JavaScript for Automation that plugins use to read the selection and to work with text and numbers, for Windows.
// `host` is the app. Returns what turns a result into text.
(host => {
  const macOnly = name => { throw new Error(host.macOnly(name)) }
  // An unknown member says what is missing instead of "undefined is not a function".
  const guard = (name, members, target = members) => new Proxy(target, {
    get: (_, key) => key in members || typeof key === "symbol" ? members[key] : macOnly(`${name}.${key}`),
    set: (_, key, value) => { members[key] = value; return true },
  })
  const string = text => guard("NSString", {
    js: text, length: text.length, toString: () => text,
    stringByApplyingTransformReverse: (transform, reverse) =>
      transform === "Any-Name" && !reverse ? string(host.names(text)) : macOnly(`NSString.stringByApplyingTransformReverse("${transform}")`),
  })
  const decimal = value => guard("NSDecimalNumber", {
    value, js: Number(value), toString: () => value, get stringValue() { return string(value) }, get doubleValue() { return Number(value) },
    decimalNumberByAdding: other => decimal(host.calculate("+", value, other.value)),
    decimalNumberBySubtracting: other => decimal(host.calculate("-", value, other.value)),
    decimalNumberByMultiplyingBy: other => decimal(host.calculate("*", value, other.value)),
    decimalNumberByDividingBy: other => decimal(host.calculate("/", value, other.value)),
    compare: other => Number(host.calculate("?", value, other.value)),
  })
  const formatter = () => {
    const members = {
      locale: { id: "" }, numberStyle: 0, minimumFractionDigits: 0, maximumFractionDigits: undefined,
      stringFromNumber: number => string(host.format(String(number.value ?? number), members.locale.id, members.numberStyle, members.minimumFractionDigits, members.maximumFractionDigits ?? (members.numberStyle ? 3 : 0))),
    }
    return guard("NSNumberFormatter", members)
  }
  const locale = id => guard("NSLocale", { id, localeIdentifier: string(id) })
  const environment = guard("NSDictionary", { objectForKey: name => { const value = host.variable(String(name)); return value === null ? { js: undefined } : string(value) } })

  const known = {
    NSUTF8StringEncoding: 4,
    NSNumberFormatterNoStyle: 0,
    NSNumberFormatterDecimalStyle: 1,
    NSFileHandle: guard("NSFileHandle", { fileHandleWithStandardInput: guard("NSFileHandle", { get readDataToEndOfFile() { return { isInput: true } } }) }),
    NSString: guard("NSString", {
      alloc: guard("NSString", { initWithDataEncoding: data => data?.isInput ? string(host.input()) : macOnly("NSString.initWithDataEncoding") }),
      stringWithString: text => string(String(text?.js ?? text)),
    }),
    NSDecimalNumber: guard("NSDecimalNumber", { decimalNumberWithString: text => decimal(host.calculate("=", String(text), "0")), get zero() { return decimal("0") }, get one() { return decimal("1") } }),
    NSNumberFormatter: guard("NSNumberFormatter", { alloc: { get init() { return formatter() } }, get new() { return formatter() } }),
    NSLocale: guard("NSLocale", { localeWithLocaleIdentifier: locale, get currentLocale() { return locale(host.language()) }, get preferredLanguages() { return { js: [string(host.language())] } } }),
    NSProcessInfo: guard("NSProcessInfo", { processInfo: guard("NSProcessInfo", { environment }) }),
    getenv: name => host.variable(String(name)) ?? undefined,
    exit: code => host.exit(Number(code)),
  }
  const unwrap = value => value?.js ?? value
  const print = (...values) => host.log(values.map(show).join(" "))
  const show = value =>
    value === undefined || value === null ? ""
    : typeof value === "object" && "js" in value ? show(value.js)
    : Array.isArray(value) ? value.map(show).join(", ")
    : typeof value === "object" ? JSON.stringify(value)
    : String(value)

  globalThis.$ = guard("$", known, text => string(String(text)))
  globalThis.ObjC = guard("ObjC", { import: () => undefined, wrap: text => string(String(text)), unwrap, deepUnwrap: unwrap, castRefToObject: unwrap })
  globalThis.console = { log: print, info: print, warn: print, error: print, debug: print }
  globalThis.Application = guard("Application", {}, () => macOnly("Application"))
  for (const name of ["Path", "Automation", "Library", "delay", "Progress"]) globalThis[name] = () => macOnly(name)
  return show
})
