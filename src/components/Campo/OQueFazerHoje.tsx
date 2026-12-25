import React, { useState } from 'react';
import { ChevronRight } from 'lucide-react';
import { Link } from 'react-router-dom';
import type { useHojeNoCampo } from '../../hooks/useHojeNoCampo';
import { enumerar } from '../../lib/hojeNoCampo';
import { fmtSalvoEm } from '../../lib/offlineCache';
import { ICONES_DAS_TAREFAS } from './iconesDasTarefas';

/** O que cabe no celular sem empurrar os botões das tarefas para longe. */
const LINHAS_A_MOSTRA = 5;

/** A lista do dia, no início do Campo: tocar na linha abre a tarefa com o lote ou os animais dela. */
export const OQueFazerHoje: React.FC<ReturnType<typeof useHojeNoCampo>> = ({
  carregando,
  linhas,
  feito,
  faltou,
  copiaDe,
}) => {
  const [todas, setTodas] = useState(false);
  const mostra =
    todas || linhas.length <= LINHAS_A_MOSTRA + 1 ? linhas : linhas.slice(0, LINHAS_A_MOSTRA);
  const vazia = !carregando && linhas.length === 0;
  return (
    <section className="campo-hoje" aria-label="O que fazer hoje" aria-busy={carregando}>
      <h2>O que fazer hoje</h2>
      {copiaDe && (
        <p className="campo-aviso">
          Sem resposta do servidor: lista guardada em {fmtSalvoEm(copiaDe)}, já com o que você
          lançou neste aparelho.
        </p>
      )}
      {carregando && <p className="campo-aviso">Vendo o que falta…</p>}
      {!carregando && linhas.length > 0 && (
        <ul>
          {mostra.map((l) => {
            const Icone = ICONES_DAS_TAREFAS[l.icone];
            return (
              <li key={l.chave}>
                <Link to={l.href} state={l.filtro ? { hoje: l.filtro } : undefined}>
                  <Icone size={28} aria-hidden="true" />
                  <span>
                    <strong>{l.titulo}</strong>
                    {l.detalhe && <small>{l.detalhe}</small>}
                    {l.atraso && <small data-atraso>{l.atraso}</small>}
                  </span>
                  <ChevronRight size={20} aria-hidden="true" />
                </Link>
              </li>
            );
          })}
        </ul>
      )}
      {!carregando && mostra.length < linhas.length && (
        <button type="button" className="campo-link" onClick={() => setTodas(true)}>
          Mostrar mais {linhas.length - mostra.length}
        </button>
      )}
      {vazia && faltou.length === 0 && (
        <p className="campo-hoje-fim">
          <strong>{feito ? 'Tudo feito por hoje' : 'Nada marcado para hoje'}</strong>
          {feito && <small>{feito}</small>}
        </p>
      )}
      {!carregando && faltou.length > 0 && (
        <p className="campo-aviso" data-atencao>
          Não deu para conferir: {enumerar(faltou)}.
        </p>
      )}
      {!carregando && feito && !(vazia && faltou.length === 0) && (
        <p className="campo-aviso">Já feito hoje: {feito}</p>
      )}
    </section>
  );
};
