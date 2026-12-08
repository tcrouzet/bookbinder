local filename, preamble = arg[1], arg[2]
local input = assert(io.open(filename, 'rb'))
local entries = pandoc.zip.Archive(input:read('*a')).entries
input:close()
local target = preamble:gsub('%-', '%%-')

-- Lift a technical entry's children into the surrounding list.
local function promote_children(xml, label, element, unwrap)
  local start, finish = xml:find(label)
  if not start then return xml end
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
