import React from 'react';
import { CheckSquare, ChevronRight, Square } from 'lucide-react';
import { PeDoCampo } from '../../../components/Campo/MolduraDoCampo';
import { concordar, quantos } from '../../../lib/concordar';
import { regrasDoAnimal } from '../../../constants/especies';

const MAX_NA_LISTA = 30;

interface Animal {
  id: string;
  brinco?: string;
  nome?: string | null;
  especie_id?: string | null;
  sexo?: string | null;
  lote_id?: string | null;
  situacao_reprodutiva?: string | null;
}

interface Props<A extends Animal> {
  pergunta: string;
  /** Um só (tocar já segue) ou vários (marca e continua pelo botão do pé). */
  varios: boolean;
  /** Nascimento: diz quem está prenha. */
  mostrarPrenhez?: boolean;
  animais: A[];
  escolhidos: A[];
  lotes: { id: string; nome: string }[];
  loteId: string;
  busca: string;
  carregando: boolean;
  aviso: string | null;
  /** Por que o animal não pode ser escolhido nesta tarefa, ou null. */
  impedido?: (a: A) => string | null;
  /** Lista aberta por "O que fazer hoje": só os animais daquela linha. */
  filtro?: { titulo: string; ids: string[] } | null;
  onTirarFiltro?: () => void;
  onLote: (id: string) => void;
  onBusca: (texto: string) => void;
  /** Enter no campo: é assim que o bastão termina a leitura. */
  onLeitura: () => void;
  onEscolher: (a: A) => void;
  onEscolhidos: (lista: A[]) => void;
  onContinuar: () => void;
  children?: React.ReactNode;
}

/** Primeira etapa das tarefas com animal: só a escolha. O que fazer com eles vem na tela seguinte. */
export function CampoEscolha<A extends Animal>({
  pergunta,
  varios,
  mostrarPrenhez,
  animais,
  escolhidos,
  lotes,
  loteId,
  busca,
  carregando,
  aviso,
  impedido,
  filtro,
  onTirarFiltro,
  onLote,
  onBusca,
  onLeitura,
  onEscolher,
  onEscolhidos,
  onContinuar,
  children,
}: Props<A>) {
  const marcados = new Set(escolhidos.map((a) => a.id));
  const doLote = (loteId || filtro) && !busca.trim() ? animais.filter((a) => !impedido?.(a)) : [];
  const faltaMarcar = doLote.some((a) => !marcados.has(a.id));
  const nomeDoLote = (id?: string | null) => lotes.find((l) => l.id === id)?.nome;
  const detalhe = (a: A) =>
    [
      mostrarPrenhez && /prenh/i.test(String(a.situacao_reprodutiva ?? '')) && 'prenha',
      !mostrarPrenhez && (a.sexo === 'M' ? 'macho' : a.sexo === 'F' ? 'fêmea' : ''),
      !loteId && nomeDoLote(a.lote_id),
      impedido?.(a),
    ]
      .filter(Boolean)
      .join(' · ');

  return (
    <div className="campo-form campo-painel" data-escolha>
      <div className="campo-ficha">
        <label>
          {pergunta}
          <input
            className="tauze-input"
            inputMode="search"
            autoComplete="off"
            placeholder="Digite o brinco ou leia o chip"
            value={busca}
            autoFocus
            onKeyDown={(e) => {
              if (e.key === 'Enter') {
                e.preventDefault();
                onLeitura();
              }
            }}
            onChange={(e) => onBusca(e.target.value)}
            aria-label="Brinco do animal"
          />
        </label>
        {lotes.length > 0 && (
          <select
            className="tauze-input"
            value={loteId}
            onChange={(e) => onLote(e.target.value)}
            aria-label="Filtrar por lote"
          >
            <option value="">Todos os lotes</option>
            {lotes.map((l) => (
              <option key={l.id} value={l.id}>
                {l.nome}
              </option>
            ))}
          </select>
        )}
        {varios && doLote.length > 0 && (
          <button
            type="button"
            className="campo-link"
            onClick={() => {
              const ids = new Set(doLote.map((a) => a.id));
              const outros = escolhidos.filter((a) => !ids.has(a.id));
              onEscolhidos(faltaMarcar ? [...outros, ...doLote] : outros);
            }}
          >
            {faltaMarcar ? 'Marcar' : 'Desmarcar'}{' '}
            {doLote.length === 1 ? 'o animal' : `os ${doLote.length}`}{' '}
            {loteId ? 'deste lote' : 'desta lista'}
          </button>
        )}
        {filtro && (
          <p className="campo-aviso">
            {filtro.titulo}: {quantos(filtro.ids.length, 'animal', 'animais')} na lista de hoje.
          </p>
        )}
        {filtro && (
          <button type="button" className="campo-link" onClick={onTirarFiltro}>
            Mostrar todos os animais
          </button>
        )}
        {aviso && (
          <p role="status" className="campo-aviso" data-atencao>
            {aviso}
          </p>
        )}
        {carregando && animais.length === 0 && <p className="campo-aviso">Carregando animais…</p>}
        {!carregando && animais.length === 0 && !aviso && (
          <p className="campo-aviso">Nenhum animal encontrado.</p>
        )}
      </div>
      <div className="campo-lado">
        {animais.length > 0 && (
          <ul className="campo-animais">
            {animais.slice(0, MAX_NA_LISTA).map((a) => (
              <li key={a.id}>
                <button
                  type="button"
                  disabled={!!impedido?.(a)}
                  onClick={() => onEscolher(a)}
                  aria-pressed={varios ? marcados.has(a.id) : undefined}
                >
                  {varios &&
                    (marcados.has(a.id) ? <CheckSquare size={22} /> : <Square size={22} />)}
                  <span className="campo-brinco">
                    {regrasDoAnimal(a.especie_id)?.identificaPeloNome
                      ? [...new Set([a.nome?.toUpperCase(), a.brinco])].filter(Boolean).join(' · ')
                      : `Brinco ${a.brinco ?? '—'}`}
                  </span>
                  <small>{detalhe(a)}</small>
                  {!varios && <ChevronRight size={18} aria-hidden="true" />}
                </button>
              </li>
            ))}
          </ul>
        )}
        {animais.length > MAX_NA_LISTA && (
          <p className="campo-aviso">
            Mostrando {MAX_NA_LISTA} de {animais.length.toLocaleString('pt-BR')}. Digite o brinco
            para achar o seu.
          </p>
        )}
        {children}
      </div>
      {varios && (
        <PeDoCampo>
          <div className="campo-pe-escolha" role="status">
            {escolhidos.length > 0
              ? concordar(`${escolhidos.length} escolhido(s)`)
              : 'Nenhum escolhido'}
            {escolhidos.length > 0 && (
              <small>{escolhidos.map((a) => a.brinco ?? '—').join(', ')}</small>
            )}
          </div>
          <button
            type="button"
            className="primary-btn"
            disabled={escolhidos.length === 0}
            onClick={onContinuar}
          >
            Continuar
          </button>
        </PeDoCampo>
      )}
    </div>
  );
}
