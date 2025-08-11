# frozen_string_literal: true

require "keg_relocate"

RSpec.describe Keg do
  subject(:keg) { described_class.new(HOMEBREW_CELLAR/"foo/1.0.0") }

  let(:dir) { mktmpdir }
  let(:file) { dir/"file.txt" }
  let(:placeholder) { "@@PLACEHOLDER@@" }

  before do
    (HOMEBREW_CELLAR/"foo/1.0.0").mkpath
  end

  def setup_file(placeholders: false)
    path = placeholders ? placeholder : dir
    file.atomic_write <<~EOS
      #{path}/file.txt
      /foo#{path}/file.txt
      foo/bar:#{path}/file.txt
      foo/bar:/foo#{path}/file.txt
      #{path}/bar.txt:#{path}/baz.txt
    EOS
  end

  def setup_relocation(placeholders: false)
    relocation = described_class::Relocation.new

    if placeholders
      relocation.add_replacement_pair :dir, placeholder, dir.to_s
    else
      relocation.add_replacement_pair :dir, dir.to_s, placeholder, path: true
    end

    relocation
  end

  specify "::text_matches_in_file" do
    setup_file

    result = described_class.text_matches_in_file(file, placeholder, [], [], nil)
    expect(result.count).to eq 0

    result = described_class.text_matches_in_file(file, dir.to_s, [], [], nil)
    expect(result.count).to eq 2
  end

  describe "#replace_text_in_files" do
    specify "with paths" do
      setup_file
      relocation = setup_relocation

      keg.replace_text_in_files(relocation, files: [file])
      contents = File.read file

      expect(contents).to eq <<~EOS
        #{placeholder}/file.txt
        /foo#{dir}/file.txt
        foo/bar:#{placeholder}/file.txt
        foo/bar:/foo#{dir}/file.txt
        #{placeholder}/bar.txt:#{placeholder}/baz.txt
      EOS
    end

    specify "with placeholders" do
      setup_file placeholders: true
      relocation = setup_relocation placeholders: true

      keg.replace_text_in_files(relocation, files: [file])
      contents = File.read file

      expect(contents).to eq <<~EOS
        #{dir}/file.txt
        /foo#{dir}/file.txt
        foo/bar:#{dir}/file.txt
        foo/bar:/foo#{dir}/file.txt
        #{dir}/bar.txt:#{dir}/baz.txt
      EOS
    end

    specify "demonstrates overzealous replacement issue" do
      # Create test content similar to the langgraph-cli issue
      content = <<~EOS
        # This is content from a Python package that should NOT be modified
        RUN pip uninstall -y pip setuptools wheel && \\
            rm -rf /usr/local/lib/python*/site-packages/pip* /usr/local/lib/python*/site-packages/setuptools* /usr/local/lib/python*/site-packages/wheel* && \\
            find /usr/local/bin -name "pip*" -delete
        
        # This should be replaced as it's an assignment
        prefix=/usr/local
      EOS

      # Test the updated regex pattern directly
      pattern = described_class::Relocation::RELOCATABLE_PATH_REGEX_PREFIX.source + Regexp.escape("/usr/local")
      regex = Regexp.new(pattern)
      
      puts "\nTesting UPDATED regex pattern: #{pattern}"
      puts "Content: #{content}"
      
      matches = content.scan(regex)
      puts "Matches found: #{matches.inspect}"
      
      # Test with gsub to see what gets replaced
      replaced = content.gsub(regex, "@@HOMEBREW_PREFIX@@")
      puts "After replacement:\n#{replaced}"
      
      # Now this should pass - no inappropriate replacement should occur
      expect(replaced).to include("rm -rf /usr/local/lib/python"), 
        "Hardcoded /usr/local paths in shell commands should NOT be replaced"
      expect(replaced).to include("find /usr/local/bin"), 
        "Hardcoded /usr/local paths in shell commands should NOT be replaced"
      expect(replaced).to include("prefix=@@HOMEBREW_PREFIX@@"), 
        "Variable assignments should still be replaced"
      
      puts "✅ SUCCESS: Fixed overzealous replacement issue!"
    end

    context "regression tests for #19743 overzealous replacement fix" do
      specify "preserves hardcoded system paths in shell commands" do
        # Real-world content that should NOT be changed
        file.atomic_write <<~EOS
          # Docker commands with hardcoded /usr/local system paths
          RUN pip uninstall -y pip setuptools wheel && \\
              rm -rf /usr/local/lib/python*/site-packages/pip* && \\
              find /usr/local/bin -name "pip*" -delete && \\
              cp /usr/local/share/something /tmp/
          
          # Python code with hardcoded paths
          DEFAULT_PATH = "/usr/local/bin"
        EOS

        relocation = described_class::Relocation.new
        relocation.add_replacement_pair :prefix, "/usr/local", "@@HOMEBREW_PREFIX@@", path: true

        keg.replace_text_in_files(relocation, files: [file])
        modified_content = File.read(file)

        # These should NOT be replaced (hardcoded system paths)
        expect(modified_content).to include('rm -rf /usr/local/lib/python')
        expect(modified_content).to include('find /usr/local/bin -name')
        expect(modified_content).to include('cp /usr/local/share/something')
        expect(modified_content).to include('DEFAULT_PATH = "/usr/local/bin"')
      end

      specify "still replaces legitimate configuration assignments" do
        # Content that SHOULD be replaced
        file.atomic_write <<~EOS
          # Build configuration that should be relocated
          prefix=/usr/local
          INSTALL_PREFIX=/usr/local
          
          # Compiler flags that should be relocated
          CFLAGS="-I/usr/local/include -Wall"
          LDFLAGS="-L/usr/local/lib"
        EOS

        relocation = described_class::Relocation.new
        relocation.add_replacement_pair :prefix, "/usr/local", "@@HOMEBREW_PREFIX@@", path: true

        keg.replace_text_in_files(relocation, files: [file])
        modified_content = File.read(file)

        # These SHOULD be replaced (configuration assignments)
        expect(modified_content).to include('prefix=@@HOMEBREW_PREFIX@@')
        expect(modified_content).to include('INSTALL_PREFIX=@@HOMEBREW_PREFIX@@')
        expect(modified_content).to include('CFLAGS="-I@@HOMEBREW_PREFIX@@/include')
        expect(modified_content).to include('LDFLAGS="-L@@HOMEBREW_PREFIX@@/lib"')
      end

      specify "works with compiler flags as before" do
        # Ensure compiler flag replacement still works
        file.atomic_write <<~EOS
          # Makefile content with compiler flags
          CFLAGS += -I/usr/local/include
          LDFLAGS += -L/usr/local/lib  
          CPPFLAGS += -isystem/usr/local/include
          LIBS += -F/usr/local/lib
        EOS

        relocation = described_class::Relocation.new
        relocation.add_replacement_pair :prefix, "/usr/local", "@@HOMEBREW_PREFIX@@", path: true

        keg.replace_text_in_files(relocation, files: [file])
        modified_content = File.read(file)

        # Compiler flags should still be replaced
        expect(modified_content).to include('-I@@HOMEBREW_PREFIX@@/include')
        expect(modified_content).to include('-L@@HOMEBREW_PREFIX@@/lib')
        expect(modified_content).to include('-isystem@@HOMEBREW_PREFIX@@/include')
        expect(modified_content).to include('-F@@HOMEBREW_PREFIX@@/lib')
      end
    end
  end
end
