local filename, preamble = arg[1], arg[2]
local input = assert(io.open(filename, 'rb'))
local entries = pandoc.zip.Archive(input:read('*a')).entries
input:close()
local target = preamble:gsub('%-', '%%-')
local merge = pandoc.json.decode(io.read('*a'))

-- Lift an entry's children into the surrounding list.
local function remove_entry(xml, start, finish, element, unwrap)
  local depth = 1
  for opening, close, ending in xml:gmatch('()<(/?)' .. element .. '%f[%s>][^>]*>()', finish + 1) do
    depth = depth + (close == '/' and -1 or 1)
    if depth == 0 then
      local children = xml:sub(finish + 1, opening - 1)
      if unwrap then children = children:match('^%s*<ol[^>]*>(.*)</ol>%s*$') or children end
      return xml:sub(1, start - 1) .. children .. xml:sub(ending)
    end
  end
  error('Unclosed navigation entry in EPUB')
end

local function promote_children(xml, label, element, unwrap)
  local start, finish = xml:find(label)
  return start and remove_entry(xml, start, finish, element, unwrap) or xml
end

local headings = {}
if merge ~= pandoc.json.null then
  for _, entry in ipairs(entries) do
    local path = entry.path:match('^EPUB/(text/[^/]+%.xhtml)$')
    if path then
      local chapter = {}
      headings[path] = chapter
      local content = entry:contents()
      local function register(level, attributes)
        local id = attributes:match('%s+id="([^"]+)"')
        if not id then return end
        local classes = ' ' .. (attributes:match('%s+class="([^"]*)"') or '') .. ' '
        local starts_page = merge.secondStartsPage
        for _, rule in ipairs(merge.ruleBreaks) do
          if classes:find(' ' .. rule[1] .. ' ', 1, true) then starts_page = rule[2] end
        end
        chapter[id] = {level = tonumber(level), starts_page = starts_page or classes:find(' bookbinder-note-start ', 1, true)}
      end
      for attributes, level in content:gmatch('<section(%s[^>]*)>%s*<h([1-6])[%s>]') do register(level, attributes) end
      for level, attributes in content:gmatch('<h([1-6])(%s[^>]*)>') do register(level, attributes) end
    end
  end
end

local function merge_entries(xml, html)
  if merge == pandoc.json.null then return xml end
  local pattern = html and '()<li%s+id="toc%-li%-%d+"[^>]*>%s*<a%s+href="([^"]+)"%s*>()(.-)()</a>()' or
    '()<navPoint[^>]*>%s*<navLabel>%s*<text>()([^<]*)()</text>%s*</navLabel>%s*<content%s+src="([^"]+)"%s*/>()'
  local items = {}
  for first, a, b, c, d, last in xml:gmatch(pattern) do
    local href, text, text_end
    if html then href, text, text_end = a, c, d else href, text, text_end = d, b, c end
    local path, id = href:match('^([^#]+)#(.+)$')
    local chapter = headings[path]
    local heading = chapter and (chapter[id] or chapter[(id:gsub('%%(%x%x)', function(byte) return string.char(tonumber(byte, 16)) end))])
    items[#items + 1] = {first = first, last = last, path = path, heading = heading, text = text, text_end = text_end}
  end
  local matches, i = {}, 1
  while i < #items do
    local first, second = items[i], items[i + 1]
    if first.heading and second.heading and first.path == second.path and first.heading.level == merge.first and
      second.heading.level == merge.second and not second.heading.starts_page then
      matches[#matches + 1] = {first, second}
      i = i + 1
    end
    i = i + 1
  end
  local separator = merge.separator:gsub('&', '&amp;'):gsub('<', '&lt;'):gsub('>', '&gt;')
  for index = #matches, 1, -1 do
    local first, second = table.unpack(matches[index])
    xml = remove_entry(xml, second.first, second.last - 1, html and 'li' or 'navPoint', html)
    xml = xml:sub(1, first.text_end - 1) .. separator .. second.text .. xml:sub(first.text_end)
  end
  if html and #matches > 0 then xml = xml:gsub('<ol class="toc">%s*</ol>', '') end
  return xml
end

local changed = false
for i, entry in ipairs(entries) do
  local path = entry.path
  if path == 'EPUB/nav.xhtml' or path == 'EPUB/toc.ncx' then
    local original = entry:contents()
    local edited
    if path == 'EPUB/nav.xhtml' then
      edited = promote_children(original, '<li[^>]*>%s*<a%s+href="[^"]*#' .. target .. '"[^>]*>Bookbinder</a>', 'li', true)
    else
      edited = original:gsub('<navPoint%s+id="navPoint%-0"[^>]*>%s*<navLabel>.-</navLabel>%s*<content%s+src="text/title_page%.xhtml"%s*/>%s*</navPoint>', '', 1)
      edited = promote_children(edited, '<navPoint[^>]*>%s*<navLabel>%s*<text>Bookbinder</text>%s*</navLabel>%s*<content%s+src="[^"]*#' .. target .. '"%s*/>', 'navPoint')
    end
    edited = merge_entries(edited, path == 'EPUB/nav.xhtml')
    if edited ~= original then
      changed = true
      entries[i] = pandoc.zip.Entry(path, edited)
    end
  end
end
if changed then
  local output = assert(io.open(filename, 'wb'))
  assert(output:write(pandoc.zip.Archive(entries):bytestring()))
  assert(output:close())
end
