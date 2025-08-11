# frozen_string_literal: true

RSpec.describe Cask::Artifact::BashCompletion, :cask do
  let(:cask) { Cask::CaskLoader.load(cask_token) }

  context "with install" do
    let(:install_phase) do
      lambda do
        cask.artifacts.select { |a| a.is_a?(described_class) }.each do |artifact|
          artifact.install_phase(command: NeverSudoSystemCommand, force: false)
        end
      end
    end

    let(:source_path) { cask.staged_path.join("test.bash") }
    let(:target_path) { cask.config.bash_completion.join("test") }
    let(:full_source_path) { cask.staged_path.join("test.bash-completion") }
    let(:full_target_path) { cask.config.bash_completion.join("test") }

    before do
      InstallHelper.install_without_artifacts(cask)
    end

    context "with completion" do
      let(:cask_token) { "with-shellcompletion" }

      it "links the completion to the proper directory" do
        install_phase.call

        expect(File).to be_identical target_path, source_path
      end
    end

    context "with long completion" do
      let(:cask_token) { "with-shellcompletion-long" }

      it "links the completion to the proper directory" do
        install_phase.call

        expect(File).to be_identical full_target_path, full_source_path
      end
    end

    context "when target is already linked from a formula with same name" do
      let(:cask_token) { "with-shellcompletion" }

      it "skips linking and shows warning" do
        # Create a fake formula directory structure
        formula_cellar_path = HOMEBREW_CELLAR/"with-shellcompletion"/"1.0.0"/"etc"/"bash_completion.d"
        formula_cellar_path.mkpath
        formula_completion_path = formula_cellar_path/"test"
        FileUtils.touch formula_completion_path

        # Create symlink from the expected location to the formula completion
        target_path.make_symlink(formula_completion_path)

        stderr = <<~EOS
          Warning: It seems there is already a Bash Completion at '#{target_path}' from formula with-shellcompletion; skipping.
        EOS

        expect(&install_phase).to output(stderr).to_stderr

        expect(target_path).to be_a_symlink
        expect(target_path.readlink).to eq(formula_completion_path)
      ensure
        # Clean up the fake formula directory
        FileUtils.rm_rf(HOMEBREW_CELLAR/"with-shellcompletion") if (HOMEBREW_CELLAR/"with-shellcompletion").exist?
      end
    end
  end
end
