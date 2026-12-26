import React, { useRef, useState } from 'react';
import { confirmar } from '../../../lib/dialogos';
import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query';
import { NotebookPen, Trash2, Upload } from 'lucide-react';
import toast from 'react-hot-toast';
import { supabase } from '../../../lib/supabase';
import { useTenant } from '../../../contexts/TenantContext';
import { usePermissions } from '../../../hooks/usePermissions';
import { useMarketIndicadores } from '../../../hooks/useMarketIndicadores';
import {
  deColeta,
  dataBR,
  formatarCotacao,
  hojeISO,
  indicadorPorId,
  lerNumeroBR,
} from '../../../lib/marketIndicators';
import {
  interpretarPlanilha,
  type CotacaoPlanilha,
  type LinhaRejeitada,
} from '../../../lib/importarCotacoes';
import { lerPlanilha } from '../../../utils/animalImport';
import './RelacaoTrocaPanel.css';

interface Linha {
  id: string;
  fazenda_id: string | null;
  indicator: string;
  date: string;
  value: number;
  origem: string;
}

const LINHAS_NA_TELA = 10;

/** Preços que o próprio cliente lança, um a um ou por planilha (MER-01). */
export const MinhasCotacoesPanel: React.FC<{ onMudou?: () => void }> = ({ onMudou }) => {
  const { activeTenantId, activeFarmId, isGlobalMode, farms } = useTenant();
  const { can } = usePermissions();
  const qc = useQueryClient();
  const arquivoRef = useRef<HTMLInputElement>(null);
  const indicadores = deColeta(useMarketIndicadores());
  const [indicador, setIndicador] = useState('boi_gordo_cepea');
  const [dia, setDia] = useState(hojeISO());
  const [precoTxt, setPrecoTxt] = useState('');
  // null = ainda não escolheu: vale a fazenda aberta no menu
  const [fazendaEscolhida, setFazendaEscolhida] = useState<string | null>(null);
  const fazenda = fazendaEscolhida ?? (isGlobalMode ? '' : (activeFarmId ?? ''));
  const [previa, setPrevia] = useState<{
    cotacoes: CotacaoPlanilha[];
    rejeitadas: LinhaRejeitada[];
  } | null>(null);

  const podeLancar = can('mercado', 'write');
  const podeExcluir = can('mercado', 'delete');

  const { data: linhas = [] } = useQuery({
    queryKey: ['market', 'cotacoes_cliente', activeTenantId],
    enabled: !!activeTenantId,
    queryFn: async (): Promise<Linha[]> => {
      const { data, error } = await supabase
        .from('mercado_cotacoes_cliente')
        .select('id, fazenda_id, indicator, date, value, origem')
        .eq('tenant_id', activeTenantId!)
        .order('date', { ascending: false })
        .order('created_at', { ascending: false })
        .limit(LINHAS_NA_TELA);
      if (error) {
        throw error;
      }
      return (data ?? []) as Linha[];
    },
  });

  const mudou = () => {
    qc.invalidateQueries({ queryKey: ['market'] });
    onMudou?.();
  };

  const gravar = useMutation({
    mutationFn: async (novas: (CotacaoPlanilha & { origem: string })[]) => {
      for (let i = 0; i < novas.length; i += 500) {
        const { error } = await supabase.from('mercado_cotacoes_cliente').upsert(
          novas.slice(i, i + 500).map((n) => ({
            ...n,
            tenant_id: activeTenantId!,
            fazenda_id: fazenda || null,
          })),
          { onConflict: 'tenant_id,indicator,date,fazenda_id' }
        );
        if (error) {
          throw new Error(
            error.code === '42501' ? 'Seu perfil não pode lançar cotações aqui.' : error.message
          );
        }
      }
      return novas.length;
    },
    onSuccess: (n) => {
      toast.success(n === 1 ? 'Cotação salva.' : `${n} cotações salvas.`);
      setPrecoTxt('');
      setPrevia(null);
      mudou();
    },
    onError: (e: Error) => toast.error(e.message),
  });

  const excluir = useMutation({
    mutationFn: async (id: string) => {
      const { error } = await supabase.from('mercado_cotacoes_cliente').delete().eq('id', id);
      if (error) {
        throw new Error(error.message);
      }
    },
    onSuccess: () => {
      toast.success('Cotação excluída.');
      mudou();
    },
    onError: (e: Error) => toast.error(e.message),
  });

  const lerArquivo = async (arquivo: File) => {
    try {
      const matriz = await lerPlanilha(arquivo);
      setPrevia(interpretarPlanilha(matriz, hojeISO()));
    } catch (e) {
      console.error('Falha ao ler a planilha de cotações:', e);
      toast.error('Não consegui abrir o arquivo. Use uma planilha .xlsx ou .csv (não .xls).');
    }
  };

  const nomeFazenda = (id: string | null) =>
    id ? (farms.find((f) => f.id === id)?.name ?? 'Outra fazenda') : 'Todas as fazendas';

  if (!podeLancar && linhas.length === 0) {
    return null;
  }

  return (
    <section className="intelligence-panel premium-card rtp">
      <div className="rtp-head">
        <div className="title-info">
          <NotebookPen size={20} className="text-brand" />
          <div>
            <h3>Minhas cotações</h3>
            <p>
              Preço que você confirmou na sua praça. O do boi gordo vale nas contas por 5 dias e vem
              antes do indicador.
            </p>
          </div>
        </div>
        {podeLancar && (
          <>
            <button
              type="button"
              className="glass-btn secondary"
              onClick={() => arquivoRef.current?.click()}
            >
              <Upload size={16} /> Importar planilha
            </button>
            <input
              ref={arquivoRef}
              type="file"
              accept=".xlsx,.csv"
              aria-label="Planilha de cotações"
              hidden
              onChange={(e) => {
                const f = e.target.files?.[0];
                if (f) {
                  void lerArquivo(f);
                }
                e.target.value = '';
              }}
            />
          </>
        )}
      </div>

      {podeLancar && (
        <form
          onSubmit={(e) => {
            e.preventDefault();
            const value = lerNumeroBR(precoTxt);
            if (!Number.isFinite(value) || value <= 0) {
              toast.error('Informe o preço. Exemplo: 312,50');
              return;
            }
            gravar.mutate([{ indicator: indicador, date: dia, value, origem: 'MANUAL' }]);
          }}
        >
          <div className="mkt-campos">
            <label>
              Produto
              <select value={indicador} onChange={(e) => setIndicador(e.target.value)}>
                {indicadores.map((i) => (
                  <option key={i.id} value={i.id}>
                    {i.nome} ({i.unidade})
                  </option>
                ))}
              </select>
            </label>
            <label>
              Dia
              <input
                type="date"
                value={dia}
                max={hojeISO()}
                required
                onChange={(e) => setDia(e.target.value)}
              />
            </label>
            <label>
              Preço
              <input
                inputMode="decimal"
                placeholder="Ex.: 312,50"
                value={precoTxt}
                onChange={(e) => setPrecoTxt(e.target.value)}
              />
            </label>
            <label>
              Vale para
              <select value={fazenda} onChange={(e) => setFazendaEscolhida(e.target.value)}>
                <option value="">Todas as fazendas</option>
                {farms.map((f) => (
                  <option key={f.id} value={f.id}>
                    {f.name}
                  </option>
                ))}
              </select>
            </label>
            <button type="submit" className="glass-btn primary" disabled={gravar.isPending}>
              {gravar.isPending ? 'Salvando…' : 'Salvar preço'}
            </button>
          </div>
        </form>
      )}

      {previa && (
        <div className="rtp-card" style={{ marginTop: 16 }}>
          <div className="rtp-linha">
            <strong>{previa.cotacoes.length}</strong>{' '}
            {previa.cotacoes.length === 1 ? 'preço pronto' : 'preços prontos'} para gravar em{' '}
            <strong>{nomeFazenda(fazenda || null)}</strong>
            {previa.rejeitadas.length > 0 &&
              ` · ${previa.rejeitadas.length} ${previa.rejeitadas.length === 1 ? 'recusado' : 'recusados'}`}
            . Preço que já existe no mesmo dia é substituído.
          </div>
          {previa.rejeitadas.length > 0 && (
            <ul className="rtp-fonte" style={{ margin: '8px 0 0', paddingLeft: 18 }}>
              {previa.rejeitadas.slice(0, 10).map((r, i) => (
                <li key={i}>
                  Linha {r.linha}: {r.motivo}
                </li>
              ))}
              {previa.rejeitadas.length > 10 && <li>e mais {previa.rejeitadas.length - 10}.</li>}
            </ul>
          )}
          <div className="mkt-acoes">
            <button
              type="button"
              className="glass-btn primary"
              disabled={previa.cotacoes.length === 0 || gravar.isPending}
              onClick={() =>
                gravar.mutate(previa.cotacoes.map((c) => ({ ...c, origem: 'PLANILHA' })))
              }
            >
              Gravar
            </button>
            <button type="button" className="glass-btn secondary" onClick={() => setPrevia(null)}>
              Cancelar
            </button>
          </div>
        </div>
      )}

      {linhas.length === 0 ? (
        <p className="rtp-fonte" style={{ marginTop: 12 }}>
          Nenhum preço lançado. A planilha pode ter as colunas data, indicador e valor, ou data e
          uma coluna por produto.
        </p>
      ) : (
        <div style={{ overflowX: 'auto', marginTop: 16 }}>
          <table className="tabela-quadro mkt-tabela">
            <thead>
              <tr>
                <th>Dia</th>
                <th>Produto</th>
                <th style={{ textAlign: 'right' }}>Preço</th>
                <th>Vale para</th>
                <th>Como entrou</th>
                {podeExcluir && <th aria-label="Ações" />}
              </tr>
            </thead>
            <tbody>
              {linhas.map((l) => (
                <tr key={l.id}>
                  <td>{dataBR(l.date)}</td>
                  <td>{indicadorPorId(l.indicator)?.nome ?? l.indicator}</td>
                  <td style={{ textAlign: 'right' }}>{formatarCotacao(Number(l.value))}</td>
                  <td>{nomeFazenda(l.fazenda_id)}</td>
                  <td>{l.origem === 'PLANILHA' ? 'Planilha' : 'Digitado'}</td>
                  {podeExcluir && (
                    <td style={{ textAlign: 'right' }}>
                      <button
                        type="button"
                        className="mkt-link"
                        aria-label={`Excluir preço de ${dataBR(l.date)}`}
                        disabled={excluir.isPending}
                        onClick={async () => {
                          if (await confirmar(`Excluir o preço de ${dataBR(l.date)}?`)) {
                            excluir.mutate(l.id);
                          }
                        }}
                      >
                        <Trash2 size={16} />
                      </button>
                    </td>
                  )}
                </tr>
              ))}
            </tbody>
          </table>
          {linhas.length === LINHAS_NA_TELA && (
            <div className="rtp-fonte">Mostrando os {LINHAS_NA_TELA} mais recentes.</div>
          )}
        </div>
      )}
    </section>
  );
};
