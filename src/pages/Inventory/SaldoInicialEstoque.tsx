import { concordar } from '../../lib/concordar';
import React, { useMemo, useRef, useState } from 'react';
import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query';
import { useNavigate } from 'react-router-dom';
import toast from 'react-hot-toast';
import { Plus, Trash2, Upload, Download, ClipboardPaste } from 'lucide-react';
import { supabase } from '../../lib/supabase';
import { mensagemAmigavel } from '../../utils/erros';
import { useFarmFilter } from '../../hooks/useFarmFilter';
import { usePermissions } from '../../hooks/usePermissions';
import { getTodayStr } from '../../utils/date';
import { Breadcrumb } from '../../components/Navigation/Breadcrumb';
import {
  MODELO_CSV,
  chaveSaldo,
  gravarSaldoInicial,
  lerTextoDeSaldo,
  linhaEstaVazia,
  linhaVazia,
  normalizarNome,
  validarLinhas,
  type LinhaSaldo,
  type ProdutoConhecido,
} from '../../lib/saldoInicialEstoque';
import { confirmar as perguntarSimNao } from '../../lib/dialogos';
import { lerTudo } from '../../utils/supabasePaging';

const celula: React.CSSProperties = { padding: '4px 6px', verticalAlign: 'top' };

/**
 * Saldo inicial do estoque (implantação). Várias linhas de uma vez, digitadas ou coladas da
 * planilha; grava como entrada "Estoque inicial" pelo mesmo fluxo do cadastro de insumo.
 */
export const SaldoInicialEstoque: React.FC = () => {
  const { can } = usePermissions();
  const podeLancar = can('logistica', 'write');
  const { activeTenantId, activeFarmId, activeFarm, canCreate } = useFarmFilter();
  const navigate = useNavigate();
  const qc = useQueryClient();
  const arquivoRef = useRef<HTMLInputElement>(null);
  const hoje = getTodayStr();
  const [data, setData] = useState(hoje);
  const [linhas, setLinhas] = useState<LinhaSaldo[]>(() => [linhaVazia(), linhaVazia()]);
  const [colado, setColado] = useState('');
  const [mostrarColar, setMostrarColar] = useState(false);

  const { data: base } = useQuery({
    queryKey: ['saldo_inicial_base', activeTenantId, activeFarmId],
    enabled: !!activeTenantId && !!activeFarmId && canCreate,
    queryFn: async () => {
      const [prod, dep, ini] = await Promise.all([
        lerTudo<any>(
          supabase
            .from('produtos')
            .select('id, nome, unidade, controla_lote, is_storable, tipo')
            .eq('tenant_id', activeTenantId as string)
            .is('deleted_at', null)
            .order('nome')
            .order('id')
        ),
        supabase
          .from('depositos')
          .select('id, nome')
          .eq('tenant_id', activeTenantId as string)
          .eq('fazenda_id', activeFarmId as string)
          .is('deleted_at', null)
          .eq('status', 'ativo')
          .order('nome'),
        lerTudo<any>(
          supabase
            .from('movimentacoes_estoque')
            .select('produto_id, deposito_id, lote')
            .eq('tenant_id', activeTenantId as string)
            .eq('tipo', 'ENTRADA')
            .eq('motivo', 'ESTOQUE_INICIAL')
            .order('id')
        ),
      ]);
      for (const r of [prod, dep, ini]) {
        if (r.error) {
          throw r.error;
        }
      }
      return {
        produtos: (prod.data ?? []) as ProdutoConhecido[],
        depositos: (dep.data ?? []) as { id: string; nome: string }[],
        comSaldo: new Set(
          (ini.data ?? []).map(
            (m: { produto_id: string; deposito_id: string; lote: string | null }) =>
              chaveSaldo(m.produto_id, m.deposito_id, m.lote === 'GERAL' ? '' : m.lote)
          )
        ),
      };
    },
  });

  const validadas = useMemo(
    () =>
      base
        ? validarLinhas(linhas, {
            produtos: base.produtos,
            depositos: base.depositos,
            saldosLancados: base.comSaldo,
            data,
            hoje,
          })
        : [],
    [linhas, base, data, hoje]
  );
  const erroPorChave = new Map(validadas.map((v) => [v.chave, v.erro]));
  const preenchidas = validadas.length;
  const comErro = validadas.filter((v) => v.erro).length;
  const nomesConhecidos = useMemo(
    () => new Set((base?.produtos ?? []).map((p) => normalizarNome(p.nome))),
    [base]
  );

  let recado: string | null = null;
  if (!podeLancar) {
    recado = 'Seu perfil não tem permissão para lançar estoque.';
  } else if (!canCreate) {
    recado = 'Escolha uma fazenda no menu para lançar o saldo inicial.';
  }
  let resumo = concordar(`${preenchidas} linha(s) pronta(s) para lançar.`);
  if (preenchidas === 0) {
    resumo = 'Nenhuma linha preenchida.';
  } else if (comErro > 0) {
    resumo = concordar(`${comErro} de ${preenchidas} linha(s) precisam de ajuste.`);
  }
  const gravar = useMutation({
    mutationFn: () =>
      gravarSaldoInicial(validadas, {
        data,
        tenantId: activeTenantId as string,
        fazendaId: activeFarmId as string,
      }),
    onSuccess: (r) => {
      toast.success(
        r.criados > 0
          ? concordar(
              `Saldo lançado em ${r.lancadas} linha(s); ${r.criados} produto(s) novo(s) cadastrado(s).`
            )
          : concordar(`Saldo lançado em ${r.lancadas} linha(s).`)
      );
      setLinhas([linhaVazia(), linhaVazia()]);
      qc.invalidateQueries({ queryKey: ['saldo_inicial_base'] });
      qc.invalidateQueries({ queryKey: ['primeiros_passos'] });
      qc.invalidateQueries({ queryKey: ['inventory_products'] });
    },
    onError: (e: Error) => toast.error(`Nada foi lançado: ${mensagemAmigavel(e)}`),
  });

  const alterar = (chave: string, campo: keyof LinhaSaldo, valor: string) =>
    setLinhas((ls) => ls.map((l) => (l.chave === chave ? { ...l, [campo]: valor } : l)));

  const acrescentar = (novas: LinhaSaldo[]) =>
    setLinhas((ls) => [...ls.filter((l) => !linhaEstaVazia(l)), ...novas, linhaVazia()]);

  const importarTexto = async (texto: string) => {
    const lidas = lerTextoDeSaldo(texto);
    if (lidas.length === 0) {
      toast.error('Não encontrei nenhuma linha. Use: produto;depósito;quantidade;custo.');
      return;
    }
    const jaDigitadas = linhas.some((l) => !linhaEstaVazia(l));
    if (
      jaDigitadas &&
      (await perguntarSimNao(
        'Substituir as linhas que já estão na tela? Cancelar acrescenta no fim.'
      ))
    ) {
      setLinhas([...lidas, linhaVazia()]);
    } else {
      acrescentar(lidas);
    }
    setColado('');
    setMostrarColar(false);
    toast.success(concordar(`${lidas.length} linha(s) trazida(s). Confira antes de lançar.`));
  };

  const lerArquivo = async (f?: File | null) => {
    if (!f) {
      return;
    }
    importarTexto(await f.text());
    if (arquivoRef.current) {
      arquivoRef.current.value = '';
    }
  };

  const baixarModelo = () => {
    const url = URL.createObjectURL(
      new Blob([`\uFEFF${MODELO_CSV}`], { type: 'text/csv;charset=utf-8' })
    );
    const a = document.createElement('a');
    a.href = url;
    a.download = 'modelo-saldo-inicial.csv';
    a.click();
    URL.revokeObjectURL(url);
  };

  const confirmar = () => {
    if (preenchidas === 0) {
      toast.error('Preencha ao menos uma linha.');
      return;
    }
    if (comErro > 0) {
      toast.error('Corrija as linhas marcadas antes de lançar.');
      return;
    }
    gravar.mutate();
  };

  return (
    <div className="animate-slide-up">
      <header className="page-header">
        <Breadcrumb
          paths={[{ label: 'Estoque', href: '/estoque/dashboard' }, { label: 'Saldo inicial' }]}
        />
        <h1 className="page-title">Saldo inicial do estoque</h1>
        <p className="page-subtitle">
          Informe o que já existe em cada depósito
          {activeFarm?.name ? ` da fazenda ${activeFarm.name}` : ''}. Cada linha vira uma entrada no
          histórico do estoque, com o custo informado.
        </p>
      </header>

      {recado ? (
        <p>{recado}</p>
      ) : base && base.depositos.length === 0 ? (
        <p>
          Esta fazenda ainda não tem depósito.{' '}
          <button
            type="button"
            className="glass-btn secondary"
            onClick={() => navigate('/estoque/deposito')}
          >
            Cadastrar depósito
          </button>
        </p>
      ) : (
        <>
          <div style={{ display: 'flex', gap: 12, alignItems: 'end', flexWrap: 'wrap' }}>
            <label style={{ fontSize: 12 }}>
              Saldo em
              <input
                className="tauze-input"
                type="date"
                max={hoje}
                value={data}
                onChange={(e) => setData(e.target.value)}
                style={{ display: 'block', marginTop: 4 }}
              />
            </label>
            <button
              type="button"
              className="glass-btn secondary"
              onClick={() => setMostrarColar((v) => !v)}
            >
              <ClipboardPaste size={14} /> Colar da planilha
            </button>
            <button
              type="button"
              className="glass-btn secondary"
              onClick={() => arquivoRef.current?.click()}
            >
              <Upload size={14} /> Importar arquivo CSV
            </button>
            <button type="button" className="glass-btn secondary" onClick={baixarModelo}>
              <Download size={14} /> Baixar modelo
            </button>
            <input
              ref={arquivoRef}
              type="file"
              accept=".csv,.txt,text/csv,text/plain"
              hidden
              onChange={(e) => lerArquivo(e.target.files?.[0])}
            />
          </div>

          {mostrarColar && (
            <div style={{ marginTop: 12 }}>
              <textarea
                className="tauze-input"
                rows={6}
                placeholder={
                  'produto;depósito;quantidade;custo\nMilho grão;Galpão principal;1500;1,35'
                }
                value={colado}
                onChange={(e) => setColado(e.target.value)}
                style={{ width: '100%', fontFamily: 'monospace' }}
                aria-label="Linhas coladas"
              />
              <button
                type="button"
                className="primary-btn"
                disabled={!colado.trim()}
                onClick={() => importarTexto(colado)}
              >
                Trazer para a tabela
              </button>
            </div>
          )}

          <datalist id="saldo-produtos">
            {(base?.produtos ?? [])
              .filter((p) => p.is_storable !== false)
              .map((p) => (
                <option key={p.id} value={p.nome} />
              ))}
          </datalist>
          <datalist id="saldo-depositos">
            {(base?.depositos ?? []).map((d) => (
              <option key={d.id} value={d.nome} />
            ))}
          </datalist>

          <div style={{ overflowX: 'auto' }}>
            <table className="tabela-quadro" style={{ marginTop: 16 }}>
              <thead>
                <tr style={{ textAlign: 'left', fontSize: 12, color: 'hsl(var(--text-muted))' }}>
                  <th style={celula}>Produto</th>
                  <th style={celula}>Depósito</th>
                  <th style={{ ...celula, width: 110 }}>Quantidade</th>
                  <th style={{ ...celula, width: 120 }}>Custo unitário</th>
                  <th style={{ ...celula, width: 80 }}>Unidade</th>
                  <th style={{ ...celula, width: 110 }}>Lote</th>
                  <th style={{ ...celula, width: 140 }}>Validade</th>
                  <th style={{ ...celula, width: 36 }} />
                </tr>
              </thead>
              <tbody>
                {linhas.map((l) => {
                  const erro = erroPorChave.get(l.chave);
                  const novo =
                    !!l.produto.trim() && !nomesConhecidos.has(normalizarNome(l.produto));
                  return (
                    <React.Fragment key={l.chave}>
                      <tr>
                        <td style={celula}>
                          <input
                            className="tauze-input"
                            list="saldo-produtos"
                            value={l.produto}
                            onChange={(e) => alterar(l.chave, 'produto', e.target.value)}
                            aria-label="Produto"
                          />
                        </td>
                        <td style={celula}>
                          <input
                            className="tauze-input"
                            list="saldo-depositos"
                            value={l.deposito}
                            onChange={(e) => alterar(l.chave, 'deposito', e.target.value)}
                            aria-label="Depósito"
                          />
                        </td>
                        <td style={celula}>
                          <input
                            className="tauze-input"
                            inputMode="decimal"
                            value={l.quantidade}
                            onChange={(e) => alterar(l.chave, 'quantidade', e.target.value)}
                            aria-label="Quantidade"
                          />
                        </td>
                        <td style={celula}>
                          <input
                            className="tauze-input"
                            inputMode="decimal"
                            placeholder="0,00"
                            value={l.custo}
                            onChange={(e) => alterar(l.chave, 'custo', e.target.value)}
                            aria-label="Custo unitário"
                          />
                        </td>
                        <td style={celula}>
                          <input
                            className="tauze-input"
                            value={l.unidade}
                            placeholder={novo ? 'un' : ''}
                            disabled={!novo}
                            onChange={(e) => alterar(l.chave, 'unidade', e.target.value)}
                            aria-label="Unidade"
                          />
                        </td>
                        <td style={celula}>
                          <input
                            className="tauze-input"
                            value={l.lote ?? ''}
                            onChange={(e) => alterar(l.chave, 'lote', e.target.value)}
                            aria-label="Lote"
                          />
                        </td>
                        <td style={celula}>
                          <input
                            className="tauze-input"
                            placeholder="DD/MM/AAAA"
                            value={l.validade ?? ''}
                            onChange={(e) => alterar(l.chave, 'validade', e.target.value)}
                            aria-label="Validade"
                          />
                        </td>
                        <td style={celula}>
                          <button
                            type="button"
                            aria-label="Remover linha"
                            onClick={() =>
                              setLinhas((ls) =>
                                ls.length > 1
                                  ? ls.filter((x) => x.chave !== l.chave)
                                  : [linhaVazia()]
                              )
                            }
                            style={{ background: 'none', border: 'none', cursor: 'pointer' }}
                          >
                            <Trash2 size={14} />
                          </button>
                        </td>
                      </tr>
                      {(erro || novo) && (
                        <tr>
                          <td
                            colSpan={6}
                            style={{
                              ...celula,
                              paddingTop: 0,
                              fontSize: 12,
                              color: erro ? 'hsl(0 70% 50%)' : 'hsl(var(--text-muted))',
                            }}
                          >
                            {erro ?? 'Produto novo: será cadastrado junto com o saldo.'}
                          </td>
                        </tr>
                      )}
                    </React.Fragment>
                  );
                })}
              </tbody>
            </table>
          </div>

          <div style={{ display: 'flex', gap: 12, alignItems: 'center', marginTop: 12 }}>
            <button
              type="button"
              className="glass-btn secondary"
              onClick={() => setLinhas((ls) => [...ls, linhaVazia()])}
            >
              <Plus size={14} /> Adicionar linha
            </button>
            <span style={{ flex: 1, fontSize: 12, color: 'hsl(var(--text-muted))' }}>{resumo}</span>
            <button
              type="button"
              className="primary-btn"
              disabled={gravar.isPending || preenchidas === 0 || comErro > 0}
              onClick={confirmar}
            >
              {gravar.isPending ? 'Lançando…' : 'Lançar saldo inicial'}
            </button>
          </div>
        </>
      )}
    </div>
  );
};
