# frozen_string_literal: true

require 'git'
require 'crystalball/source_diff'

module Crystalball
  # Wrapper class representing Git repository
  class GitRepo
    attr_reader :repo_path

    class << self
      # @return [Crystalball::GitRepo] instance for given path
      def open(repo_path)
        path = Pathname(repo_path)
        new(path) if exists?(path)
      end

      # Check for a Git checkout, including linked worktrees.
      def exists?(path)
        path.join('.git').directory? || path.join('.git').file?
      end
    end

    # @param [Pathname] repo_path path to repository root folder
    def initialize(repo_path)
      @repo_path = repo_path
    end

    # Proxy all unknown calls to `Git` object
    def method_missing(method, *args, &block)
      repo.public_send(method, *args, &block)
    end

    def respond_to_missing?(method, *)
      repo.respond_to?(method, false)
    end

    # Creates diff
    #
    # @param [String] from starting commit to build a diff. Default: HEAD
    # @param [String] to ending commit to build a diff. Default: nil, will build diff of uncommitted changes
    # @return [SourceDiff]
    def diff(from = 'HEAD', to = nil)
      SourceDiff.new(repo.diff(from, to))
    end

    private

    def repo
      @repo ||= Git.open(repo_path)
    end
  end
end
