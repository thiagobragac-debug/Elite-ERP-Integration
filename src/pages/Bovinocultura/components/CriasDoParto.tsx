import React from 'react';
import { Plus, Trash2 } from 'lucide-react';
import { quantia } from '../../../utils/format';
import { numeroBr } from '../../../utils/numeroDigitado';
import { regrasDoAnimal, temControleDeVermes, usaMetasDoGado } from '../../../constants/especies';

export interface CriaParto {
  /** Preenchido quando a cria já está no rebanho (edição do parto). */
  animal_id?: string;
  vivo: boolean;
  sexo: 'Macho' | 'Fêmea';
  /** No cavalo é o nome: sem marca, o nome identifica o animal. */
  brinco: string;
  peso: string;
  /** Nome já gravado da cria que está no rebanho. */
  nome?: string | null;
}

export const novaCria = (): CriaParto => ({ vivo: true, sexo: 'Macho', brinco: '', peso: '' });

/** Ovelha e cabra chegam a quatro crias no mesmo parto (o máximo que o servidor aceita). */
export const maximoDeCrias = (especieId?: string | null): number =>
  temControleDeVermes(especieId) ? 4 : 3;

/** Primeiro erro das crias informadas, ou null. O peso aceito é o da espécie da matriz. */
export function erroDasCrias(crias: CriaParto[], especieId?: string | null): string | null {
  const pesoMax = regrasDoAnimal(especieId)?.pesoNascerMaxKg ?? Infinity;
  const brincos = new Set<string>();
  const rotulo = regrasDoAnimal(especieId)?.identificaPeloNome ? 'nome' : 'brinco';
  for (const c of crias) {
    if (!c.vivo) {
      continue;
    }
    const peso = numeroBr(c.peso);
    if (
      c.peso.trim() &&
      !(peso >= (temControleDeVermes(especieId) ? 0.5 : 0.001) && peso <= pesoMax)
    ) {
      return `Peso ao nascer deve estar entre ${temControleDeVermes(especieId) ? '0,5' : '1'} e ${quantia(pesoMax)} kg.`;
    }
    const b = c.brinco.trim().toUpperCase();
    if (b && brincos.has(b)) {
      return `O ${rotulo} ${c.brinco.trim()} está repetido nas crias.`;
    }
    brincos.add(b);
  }
  return null;
}

/** Formato que o servidor grava (uma linha por cria). */
export const criasParaEnvio = (crias: CriaParto[]) =>
  crias.map((c) => ({
    animal_id: c.animal_id ?? null,
    vivo: c.vivo,
    sexo: c.sexo,
    brinco: c.brinco.trim() || null,
    peso_nascimento: c.peso.trim() ? String(numeroBr(c.peso)) : null,
  }));

interface Props {
  crias: CriaParto[];
  onChange: (crias: CriaParto[]) => void;
  cadastrar: boolean;
  onCadastrar: (v: boolean) => void;
  /** Espécie da mãe: muda quantas crias cabem e o peso de exemplo. */
  especieId?: string | null;
}

export const CriasDoParto: React.FC<Props> = ({
  crias,
  onChange,
  cadastrar,
  onCadastrar,
  especieId,
}) => {
  const upd = (i: number, patch: Partial<CriaParto>) =>
    onChange(crias.map((c, k) => (k === i ? { ...c, ...patch } : c)));
  const miudos = temControleDeVermes(especieId);
  const peloNome = !!regrasDoAnimal(especieId)?.identificaPeloNome;
  const jaCadastradas = crias.some((c) => c.animal_id);

  return (
    <div
      style={{ gridColumn: 'span 2', display: 'flex', flexDirection: 'column', gap: 12 }}
      role="group"
      aria-label="Crias do parto"
    >
      {crias.map((c, i) => (
        <div
          key={c.animal_id ?? i}
          style={{
            display: 'grid',
            gridTemplateColumns: 'repeat(auto-fit, minmax(130px, 1fr)) 36px',
            gap: 10,
            alignItems: 'end',
          }}
        >
          <div className="tauze-field-group">
            <label className="tauze-label" htmlFor={`cria-vivo-${i}`}>
              {crias.length > 1 ? `Cria ${i + 1}` : 'Cria'}
            </label>
            <select
              id={`cria-vivo-${i}`}
              className="tauze-input"
              disabled={!!c.animal_id}
              value={c.vivo ? 'V' : 'M'}
              onChange={(e) => upd(i, { vivo: e.target.value === 'V' })}
            >
              <option value="V">Nasceu viva</option>
              <option value="M">Nasceu morta</option>
            </select>
          </div>
          <div className="tauze-field-group">
            <label className="tauze-label" htmlFor={`cria-sexo-${i}`}>
              Sexo
            </label>
            <select
              id={`cria-sexo-${i}`}
              className="tauze-input"
              value={c.sexo}
              onChange={(e) => upd(i, { sexo: e.target.value as CriaParto['sexo'] })}
            >
              <option value="Macho">Macho</option>
              <option value="Fêmea">Fêmea</option>
            </select>
          </div>
          <div className="tauze-field-group">
            <label className="tauze-label" htmlFor={`cria-brinco-${i}`}>
              {peloNome ? 'Nome' : 'Brinco'}
            </label>
            <input
              id={`cria-brinco-${i}`}
              className="tauze-input"
              placeholder={peloNome ? 'Pode dar depois' : 'Provisório'}
              // o nome de quem já está no rebanho muda no cadastro dele, junto com a marca
              disabled={!c.vivo || (c.animal_id ? peloNome : !cadastrar)}
              value={peloNome && c.animal_id ? c.nome || c.brinco : c.brinco}
              onChange={(e) => upd(i, { brinco: e.target.value })}
            />
          </div>
          <div className="tauze-field-group">
            <label className="tauze-label" htmlFor={`cria-peso-${i}`}>
              Peso (kg)
            </label>
            <input
              id={`cria-peso-${i}`}
              className="tauze-input"
              inputMode="decimal"
              placeholder={miudos ? 'Ex.: 3,5' : 'Ex.: 32'}
              disabled={!c.vivo}
              value={c.peso}
              onChange={(e) => upd(i, { peso: e.target.value })}
            />
          </div>
          {crias.length > 1 && !c.animal_id ? (
            <button
              type="button"
              className="action-dot delete"
              title={`Remover cria ${i + 1}`}
              aria-label={`Remover cria ${i + 1}`}
              onClick={() => onChange(crias.filter((_, k) => k !== i))}
            >
              <Trash2 size={16} />
            </button>
          ) : (
            <span />
          )}
        </div>
      ))}
      <div style={{ display: 'flex', gap: 16, alignItems: 'center', flexWrap: 'wrap' }}>
        {crias.length < maximoDeCrias(especieId) && (
          <button
            type="button"
            className="secondary-btn"
            onClick={() => onChange([...crias, novaCria()])}
          >
            <Plus size={14} /> {crias.length === 1 ? 'Parto de gêmeos' : 'Mais uma cria'}
          </button>
        )}
        {!jaCadastradas && (
          <label
            style={{
              display: 'flex',
              gap: 8,
              alignItems: 'center',
              fontSize: 13,
              whiteSpace: 'nowrap',
            }}
          >
            <input
              type="checkbox"
              style={{ width: 16, height: 16, flex: 'none' }}
              checked={cadastrar}
              onChange={(e) => onCadastrar(e.target.checked)}
            />
            Cadastrar no rebanho
          </label>
        )}
      </div>
      <span style={{ fontSize: 12, color: 'hsl(var(--text-muted))' }}>
        {cadastrar || jaCadastradas
          ? `Entra no lote da mãe, com pai e raça pela cobertura. ${
              peloNome
                ? 'Sem nome, aparece como CRIA-mãe-ano até você dar o nome no cadastro.'
                : `Sem brinco recebe um provisório (${usaMetasDoGado(especieId) ? 'BZ' : 'CRIA'}-mãe-ano) para trocar na marcação.`
            }`
          : 'O parto conta nos indicadores, mas a cria não entra no rebanho.'}
      </span>
    </div>
  );
};
