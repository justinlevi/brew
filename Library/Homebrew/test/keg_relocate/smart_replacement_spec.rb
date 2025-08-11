# frozen_string_literal: true

require "keg_relocate"

RSpec.describe Keg do
  subject(:keg) { described_class.new(HOMEBREW_CELLAR/"test_formula/1.0.0") }

  let(:tmpdir) { mktmpdir }
  let(:test_file) { tmpdir/"test.txt" }

  before do
    (HOMEBREW_CELLAR/"test_formula/1.0.0").mkpath
    
    # Set up a mock keg directory structure
    (keg.path/"bin").mkpath
    (keg.path/"bin"/"existing_tool").write("#!/bin/bash\necho 'tool'")
    (keg.path/"lib").mkpath
    (keg.path/"lib"/"libtest.so").write("binary content")
  end

  describe "#replace_text_in_files with smart replacement when HOMEBREW_PREFIX=/usr/local" do
    before do
      # Mock HOMEBREW_PREFIX to be /usr/local for this test
      stub_const("HOMEBREW_PREFIX", Pathname.new("/usr/local"))
    end

    specify "preserves hardcoded system paths in shell commands" do
      test_file.atomic_write <<~EOS
        # Docker commands with hardcoded /usr/local system paths
        RUN pip uninstall -y pip setuptools wheel && \\
            rm -rf /usr/local/lib/python*/site-packages/pip* && \\
            find /usr/local/bin -name "pip*" -delete && \\
            cp /usr/local/share/something /tmp/

        # Python code with hardcoded paths that don't exist in keg
        DEFAULT_PATH = "/usr/local/bin/nonexistent"
      EOS

      relocation = described_class::Relocation.new
      relocation.add_replacement_pair :prefix, "/usr/local", "@@HOMEBREW_PREFIX@@", path: true

      keg.replace_text_in_files(relocation, files: [test_file])
      modified_content = File.read(test_file)

      # These should NOT be replaced (hardcoded system paths that don't exist in keg)
      expect(modified_content).to include('rm -rf /usr/local/lib/python')
      expect(modified_content).to include('find /usr/local/bin -name')
      expect(modified_content).to include('cp /usr/local/share/something')
      expect(modified_content).to include('DEFAULT_PATH = "/usr/local/bin/nonexistent"')
    end

    specify "still replaces paths that exist in the keg" do
      test_file.atomic_write <<~EOS
        # This should be replaced since existing_tool exists in keg
        exec /usr/local/bin/existing_tool

        # This should be replaced since lib directory exists in keg
        LDFLAGS="-L/usr/local/lib"

        # This should be replaced since it's a base assignment
        prefix=/usr/local
      EOS

      relocation = described_class::Relocation.new
      relocation.add_replacement_pair :prefix, "/usr/local", "@@HOMEBREW_PREFIX@@", path: true

      keg.replace_text_in_files(relocation, files: [test_file])
      modified_content = File.read(test_file)

      # These SHOULD be replaced (paths that exist in keg or base assignments)
      expect(modified_content).to include('exec @@HOMEBREW_PREFIX@@/bin/existing_tool')
      expect(modified_content).to include('LDFLAGS="-L@@HOMEBREW_PREFIX@@/lib"')
      expect(modified_content).to include('prefix=@@HOMEBREW_PREFIX@@')
    end

    specify "solves the original langgraph-cli issue when HOMEBREW_PREFIX=/usr/local" do
      # Mock HOMEBREW_PREFIX to be /usr/local for this test
      stub_const("HOMEBREW_PREFIX", Pathname.new("/usr/local"))

      # Create the exact problematic content from langgraph-cli
      test_file.atomic_write <<~EOS
        RUN pip uninstall -y pip setuptools wheel && \\
            rm -rf /usr/local/lib/python*/site-packages/pip* /usr/local/lib/python*/site-packages/setuptools* /usr/local/lib/python*/site-packages/wheel* && \\
            find /usr/local/bin -name "pip*" -delete
        
        # This should still be replaced as it's an assignment
        prefix=/usr/local
      EOS

      relocation = described_class::Relocation.new
      relocation.add_replacement_pair :prefix, "/usr/local", "@@HOMEBREW_PREFIX@@", path: true

      keg.replace_text_in_files(relocation, files: [test_file])
      modified_content = File.read(test_file)

      # The original issue: these hardcoded system paths should NOT be replaced
      expect(modified_content).to include('rm -rf /usr/local/lib/python')
      expect(modified_content).to include('find /usr/local/bin -name')
      
      # But assignments should still be replaced
      expect(modified_content).to include('prefix=@@HOMEBREW_PREFIX@@')
      
      # This ensures identical bottle contents regardless of build prefix
      # When HOMEBREW_PREFIX=/usr/local, hardcoded paths stay as /usr/local  
      # When HOMEBREW_PREFIX=/opt/homebrew, the smart logic doesn't apply and normal replacement happens
    end
  end
end