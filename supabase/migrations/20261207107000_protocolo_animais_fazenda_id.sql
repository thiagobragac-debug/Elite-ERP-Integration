-- O trigger trg_protocolo_animais_inherit (função compartilhada trg_inherit_animal_especie_aptidao)
-- atribui NEW.fazenda_id, mas protocolo_animais não tinha a coluna: todo INSERT falhava.
-- Adiciona a coluna (herdada do animal pelo trigger) sem alterar a função compartilhada.
ALTER TABLE protocolo_animais ADD COLUMN IF NOT EXISTS fazenda_id uuid REFERENCES fazendas(id);
