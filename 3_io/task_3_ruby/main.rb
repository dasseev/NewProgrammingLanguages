# encoding: UTF-8

def path_key(path)
  full = File.expand_path(path).tr('\\', '/')
  Gem.win_platform? ? full.downcase : full
end

def load_inventory(path)
  text = File.binread(path).force_encoding(Encoding::UTF_8)
  raise 'Inventory must be valid UTF-8.' unless text.valid_encoding?
  text = text.delete_prefix("\uFEFF")
  seen = {}
  records = []
  text.each_line.with_index(1) do |line, index|
    line = line.delete_suffix("\n").delete_suffix("\r")
    next if line.empty?
    fields = line.split("\t", -1)
    raise "Invalid inventory record at line #{index}." unless fields.length == 2 && fields[1].match?(/\A[0-9]+\z/)
    relative = fields[0]
    parts = relative.tr('\\', '/').split('/', -1)
    if relative.empty? || relative.match?(/[\x00-\x1f<>:"|?*]/) || relative.start_with?('/', '\\') ||
       parts.any? { |part| part.empty? || ['.', '..'].include?(part) || part.end_with?(' ', '.') }
      raise "Unsafe relative path at line #{index}."
    end
    # Windows device names must not be treated as ordinary files.
    if parts.any? { |part| part.match?(/\A(?:CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9])(?:\.|\z)/i) }
      raise "Reserved path at line #{index}."
    end
    normalized = parts.join('/')
    key = Gem.win_platform? ? normalized.downcase : normalized
    raise "Duplicate path at line #{index}." if seen[key]
    seen[key] = true
    records << [normalized, Integer(fields[1], 10)]
  end
  records
end

def checked_path(root, relative)
  path = root
  relative.split('/').each do |part|
    path = File.join(path, part)
    begin
      stat = File.lstat(path)
      raise "Symbolic links are forbidden: #{relative}" if stat.symlink?
      real = path_key(File.realpath(path))
      prefix = path_key(root) + '/'
      raise "Path leaves the root directory: #{relative}" unless real.start_with?(prefix)
    rescue Errno::ENOENT, Errno::ENOTDIR
      # Still return a lexical path inside the root; it will be reported MISSING.
    end
  end
  path
end

def verify_files(root, records)
  counts = {'OK' => 0, 'MISSING' => 0, 'SIZE_MISMATCH' => 0}
  lines = ["status\tpath\texpected_bytes\tactual_bytes"]
  records.each do |relative, expected|
    path = checked_path(root, relative)
    actual = File.file?(path) ? File.size(path) : nil
    status = actual.nil? ? 'MISSING' : actual == expected ? 'OK' : 'SIZE_MISMATCH'
    counts[status] += 1
    lines << [status, relative, expected, actual.nil? ? '-' : actual].join("\t")
  end
  lines << counts.map { |key, count| "#{key}=#{count}" }.join(' ')
  [lines.join("\n") + "\n", counts]
end

def run
  if ARGV == ['--help']
    puts 'Usage: ruby main.rb <directory> <inventory.tsv> <report.txt>'
    return 0
  end
  raise 'Usage: ruby main.rb <directory> <inventory.tsv> <report.txt>' unless ARGV.length == 3
  directory, inventory, output = ARGV
  root = File.expand_path(directory)
  raise 'Root directory is missing or is a symbolic link.' unless File.directory?(root) && !File.lstat(root).symlink?
  root = File.realpath(root)
  records = load_inventory(inventory)
  # Validate every path before writing any report, including missing paths.
  paths = records.map { |relative, _| checked_path(root, relative) }
  raise 'Report must not replace an input.' if ([inventory] + paths).any? { |path| path_key(path) == path_key(output) }
  raise 'Report already exists; choose a new output name.' if File.exist?(output) || File.symlink?(output)
  report, counts = verify_files(root, records)
  File.open(output, File::WRONLY | File::CREAT | File::EXCL, encoding: 'UTF-8') { |file| file.write(report) }
  print report
  puts "Report: #{output}"
  counts['MISSING'].zero? && counts['SIZE_MISMATCH'].zero? ? 0 : 1
end

begin
  STDOUT.set_encoding(Encoding::UTF_8)
  STDERR.set_encoding(Encoding::UTF_8)
  exit run
rescue StandardError => error
  warn "Error: #{error.message}"
  exit 2
end
