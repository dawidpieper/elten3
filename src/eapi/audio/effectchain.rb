# A part of Elten - EltenLink / Elten Network desktop client.
# Copyright (C) 2014-2026 Dawid Pieper
# Elten is free software: you can redistribute it and/or modify it under the terms of the GNU General Public License, version 3.

module Audio
  class VSTEffect < Bass::VST
    def initialize(file, node, priority = 0)
      super(file, node.handle, priority)
      raise Error, "Cannot load VST #{file}: #{Bass.error_name}" if !loaded?
    end

    def close
      editor_hide
      free if loaded?
    end
  end

  class EffectChain
    MAX_PRIORITY = 2**31 - 1
    attr_reader :effects

    def initialize(target)
      @target = target
      @effects = []
    end

    def add(file)
      priority = @effects.empty? ? MAX_PRIORITY : @effects.last.priority - 1
      effect = VSTEffect.new(file, @target, priority)
      @effects << effect
      effect
    end

    def remove(index)
      @effects.delete_at(index)&.close
    end

    def move(index, position)
      return if index == position || !@effects[index] || !@effects[position]
      @effects.insert(position, @effects.delete_at(index))
      @effects.each_with_index do |effect, i|
        priority = MAX_PRIORITY - i
        effect.priority = priority if effect.priority != priority
      end
    end

    def target=(node)
      return if node.equal?(@target)
      chain = self.class.new(node)
      @effects.each do |effect|
        copy = chain.add(effect.file)
        copy.import(:bank, effect.export(:bank))
        copy.bypass = effect.bypass
      end
      close
      @effects.replace(chain.effects)
      @target = node
    rescue Exception
      chain&.close
      raise
    end

    def close
      @effects.each(&:close)
      @effects.clear
    end
  end
end
