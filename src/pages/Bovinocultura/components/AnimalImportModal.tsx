import { quantia } from '../../../utils/format';
import { concordar, quantos } from '../../../lib/concordar';
import React, { useMemo, useRef, useState } from 'react';
import {
  Upload,
  FileSpreadsheet,
  Download,
  CheckCircle,
  AlertTriangle,
  XCircle,
  Loader2,
} from 'lucide-react';
import { useQuery, useQueryClient } from '@tanstack/react-query';
import { SidePanel } from '../../../components/Layout/SidePanel';
import { ModernTable } from '../../../components/DataTable/ModernTable';
import {
  cadastroDaEspecie,
  ESPECIE_DO_CADASTRO,
  RACAS_POR_ESPECIE,
  soDaEspecie,
  usaMetasDoGado,
  type EspecieId,
  pesagemMinKg,
} from '../../../constants/especies';
import { supabase } from '../../../lib/supabase';
import { foiTempoEsgotado } from '../../../lib/tempoEsgotado';
import { useTenantFarm } from '../../../contexts/TenantContext';
import { getTodayStr } from '../../../utils/date';
import { chunk } from '../../../utils/supabasePaging';
import { CampoValorImplantacao } from '../../../components/Forms/CampoValorImplantacao';
import { preencherValorImplantacao, type UnidadeValor } from '../../../utils/valorImplantacao';
import {
  IMPORT_BLOCK_SIZE,
  IMPORT_MIN_BLOCK_SIZE,
  IMPORT_COLUMNS,
  IMPORT_MAX_ROWS,
  lerPlanilha,
  modeloCsv,
  relatorioErrosCsv,
  validarPlanilha,
  type FalhaImportacao,
  type ImportRowPayload,
  type ImportRowResult,
} from '../../../utils/animalImport';

interface AnimalImportModalProps {
  isOpen: boolean;
  onClose: () => void;
  activeTenantId: string;
  /** Fazenda ativa (null em Visão Global: o usuário escolhe no painel). */
  activeFarmId: string | null;
  /** Limite de animais do plano e quantos o rebanho já tem (aviso prévio; o servidor é quem confere). */
  animalsLimit: number;
  animalsAtuais: number;
  /** Vagas que o servidor informou, com a tolerância do plano. Sem elas, vale a conta limite menos rebanho. */
  vagas?: number;
  onImported: (importados: number) => void;
  /** Criação aberta; vazio = a fazenda só tem gado. */
  especieId?: string | null;
}

type Etapa = 'upload' | 'preview' | 'importando' | 'concluido';

interface ResultadoImportacao {
  importados: number;
  categoriasAjustadas: number;
  falhas: FalhaImportacao[];
  naoProcessadas: number;
  limitePlano: { limite: number; usados: number; vagas: number } | null;
  interrompidoPor: string | null;
}

function baixarArquivo(nome: string, conteudo: string, tipo = 'text/csv;charset=utf-8') {
  const url = URL.createObjectURL(new Blob([conteudo], { type: tipo }));
  const a = document.createElement('a');
  a.href = url;
  a.download = nome;
  document.body.appendChild(a);
  a.click();
  a.remove();
  URL.revokeObjectURL(url);
}

const MAX_TENTATIVAS_POR_BLOCO = 4;

export const AnimalImportModal: React.FC<AnimalImportModalProps> = ({
  isOpen,
  onClose,
  activeTenantId,
  activeFarmId,
  animalsLimit,
  animalsAtuais,
  vagas,
  especieId,
  onImported,
}) => {
  const { farms, isGlobalMode } = useTenantFarm();
  const queryClient = useQueryClient();
  const inputRef = useRef<HTMLInputElement>(null);
  const pararRef = useRef(false);

  const [etapa, setEtapa] = useState<Etapa>('upload');
  const [nomeArquivo, setNomeArquivo] = useState('');
  const [matriz, setMatriz] = useState<unknown[][] | null>(null);
  const [lendo, setLendo] = useState(false);
  const [erroLeitura, setErroLeitura] = useState<string | null>(null);
  const [arrastando, setArrastando] = useState(false);
  const [soComProblema, setSoComProblema] = useState(false);
  const [progresso, setProgresso] = useState({ feitas: 0, total: 0 });
  const [resultado, setResultado] = useState<ResultadoImportacao | null>(null);
  const [fazendaEscolhida, setFazendaEscolhida] = useState('');
  const [manterCategoria, setManterCategoria] = useState(false);
  const [implantacao, setImplantacao] = useState(true);
  const [valorPadrao, setValorPadrao] = useState<{ preco: number | null; unidade: UnidadeValor }>({
    preco: null,
    unidade: 'CAB',
  });

  const fazendaId =
    (!isGlobalMode && activeFarmId) || fazendaEscolhida || (farms.length === 1 ? farms[0].id : '');
  const precisaEscolherFazenda = isGlobalMode || !activeFarmId;

  // Reabre limpo a cada abertura (ajuste de estado durante a renderização, sem efeito)
  const [abertoAntes, setAbertoAntes] = useState(false);
  if (abertoAntes !== isOpen) {
    setAbertoAntes(isOpen);
    if (isOpen) {
      setEtapa('upload');
      setNomeArquivo('');
      setMatriz(null);
      setErroLeitura(null);
      setResultado(null);
      setSoComProblema(false);
      setProgresso({ feitas: 0, total: 0 });
      setManterCategoria(false);
      setImplantacao(true);
      setValorPadrao({ preco: null, unidade: 'CAB' });
    }
  }

  // Lotes, pastos, raças e categorias que a planilha pode citar
  const { data: contexto } = useQuery({
    queryKey: ['animal-import-contexto', activeTenantId, fazendaId, especieId ?? null],
    enabled: isOpen && !!activeTenantId && !!fazendaId,
    staleTime: 60_000,
    queryFn: async () => {
      const filtroFazenda = `fazenda_id.eq.${fazendaId},fazenda_id.is.null`;
      const [lotes, pastos, racas, categorias] = await Promise.all([
        soDaEspecie(
          supabase.from('lotes').select('id, nome, status').eq('tenant_id', activeTenantId),
          especieId || ESPECIE_DO_CADASTRO.especie_id
        )
          .or(filtroFazenda)
          .is('deleted_at', null)
          .in('status', ['ATIVO', 'PENDENTE', 'Ativo', 'Pendente']),
        supabase
          .from('pastos')
          .select('id, nome')
          .eq('tenant_id', activeTenantId)
          .or(filtroFazenda)
          .is('deleted_at', null),
        supabase
          .from('categorias_sistema')
          .select('nome')
          .eq('tenant_id', activeTenantId)
          .eq('modulo', 'racas')
          .eq('is_active', true),
        supabase
          .from('categorias_sistema')
          .select('nome')
          .eq('tenant_id', activeTenantId)
          .eq('modulo', 'bovinocultura')
          .eq('is_active', true),
      ]);
      // o cadastro de raças e categorias da fazenda é do gado; as outras criações usam a tabela delas
      const doGado = usaMetasDoGado(especieId);
      return {
        lotes: (lotes.data ?? []) as { id: string; nome: string }[],
        pastos: (pastos.data ?? []) as { id: string; nome: string }[],
        racas: doGado
          ? ((racas.data ?? []) as { nome: string }[]).map((r) => r.nome)
          : (RACAS_POR_ESPECIE[especieId as EspecieId] ?? []).map((r) => r.raca),
        categorias: doGado
          ? ((categorias.data ?? []) as { nome: string }[]).map((c) => c.nome)
          : [],
      };
    },
  });

  const validacao = useMemo(
    () =>
      matriz && contexto
        ? validarPlanilha(matriz, {
            especieId,
            hoje: getTodayStr(),
            lotes: contexto.lotes,
            pastos: contexto.pastos,
            racas: contexto.racas,
            categorias: contexto.categorias,
          })
        : null,
    [matriz, contexto, especieId]
  );

  const linhasValidas = useMemo(
    () =>
      (validacao?.linhas ?? []).filter((l) => l.payload).map((l) => l.payload as ImportRowPayload),
    [validacao]
  );

  const semValor = linhasValidas.filter((l) => l.valor_compra === null);
  const semValorNemPeso = semValor.filter((l) => !l.peso_atual).length;
  const comCategoria = linhasValidas.filter((l) => l.categoria).length;

  const linhasVisiveis = useMemo(() => {
    const todas = validacao?.linhas ?? [];
    return (soComProblema ? todas.filter((l) => l.erros.length + l.avisos.length > 0) : todas).map(
      (l) => ({ ...l, id: l.linha })
    );
  }, [validacao, soComProblema]);

  const passaDoLimite =
    Number.isFinite(animalsLimit) &&
    animalsLimit < 999999 &&
    linhasValidas.length > (vagas ?? animalsLimit - animalsAtuais);

  const abrirArquivo = async (file: File | undefined | null) => {
    if (!file) {
      return;
    }
    setLendo(true);
    setErroLeitura(null);
    try {
      const m = await lerPlanilha(file);
      if (m.length - 1 > IMPORT_MAX_ROWS) {
        throw new Error(
          `A planilha tem ${quantos(m.length - 1, 'linha', 'linhas')}. O máximo por arquivo é ${IMPORT_MAX_ROWS.toLocaleString('pt-BR')}: divida em partes.`
        );
      }
      setMatriz(m);
      setNomeArquivo(file.name);
      setEtapa('preview');
    } catch (err: any) {
      setErroLeitura(err?.message || 'Não foi possível ler o arquivo.');
    } finally {
      setLendo(false);
      if (inputRef.current) {
        inputRef.current.value = '';
      }
    }
  };

  const importar = async () => {
    if (!validacao || linhasValidas.length === 0 || !fazendaId) {
      return;
    }
    pararRef.current = false;
    setEtapa('importando');
    setProgresso({ feitas: 0, total: linhasValidas.length });
    const res: ResultadoImportacao = {
      importados: 0,
      categoriasAjustadas: 0,
      falhas: [],
      naoProcessadas: 0,
      limitePlano: null,
      interrompidoPor: null,
    };
    const prontas = preencherValorImplantacao(
      linhasValidas,
      valorPadrao.preco,
      valorPadrao.unidade
    ).map((l) => ({
      ...l,
      ...(manterCategoria ? { categoria_fixa: true } : {}),
      ...(implantacao ? { implantacao: true } : {}),
    }));
    const blocos = chunk(prontas, IMPORT_BLOCK_SIZE);
    let processadas = 0;

    blocosLoop: for (let b = 0; b < blocos.length; b++) {
      if (pararRef.current) {
        res.interrompidoPor = 'Importação interrompida por você.';
        res.naoProcessadas = blocos.slice(b).flat().length;
        break;
      }
      let pendentes = blocos[b];
      const tamanhoInicial = pendentes.length;
      let tamanho = pendentes.length;
      for (
        let tentativa = 0;
        tentativa < MAX_TENTATIVAS_POR_BLOCO && pendentes.length > 0;
        tentativa++
      ) {
        const envio = pendentes.slice(0, tamanho);
        const aguardando = pendentes.slice(tamanho);
        const { data, error } = await supabase.rpc('rpc_importar_animais', {
          p_tenant_id: activeTenantId,
          p_fazenda_id: fazendaId,
          p_linhas: usaMetasDoGado(especieId)
            ? envio
            : envio.map((l) => ({ ...l, ...cadastroDaEspecie(especieId) })),
        });

        if (error) {
          // o servidor cancelou por demora e nada deste envio ficou gravado: tenta com metade
          if (foiTempoEsgotado(error) && envio.length > IMPORT_MIN_BLOCK_SIZE) {
            tamanho = Math.max(IMPORT_MIN_BLOCK_SIZE, Math.floor(envio.length / 2));
            tentativa--;
            continue;
          }
          // "Linha N (brinco X): ..." = falha de uma linha específica: tira e tenta o resto.
          const m = /^Linha (\d+)/.exec(error.message || '');
          const alvo = m ? pendentes.find((p) => p.linha === Number(m[1])) : undefined;
          if (alvo) {
            res.falhas.push({ linha: alvo.linha, brinco: alvo.brinco, erro: error.message });
            pendentes = pendentes.filter((p) => p !== alvo);
            continue;
          }
          res.interrompidoPor = foiTempoEsgotado(error)
            ? 'O servidor demorou demais neste envio e nada dele foi gravado. Tente de novo em alguns minutos com as linhas que faltaram.'
            : error.message || 'Erro ao gravar o bloco.';
          res.naoProcessadas = pendentes.length + blocos.slice(b + 1).flat().length;
          break blocosLoop;
        }

        const r = (data ?? {}) as {
          ok?: boolean;
          importados?: number;
          categorias_ajustadas?: number;
          codigo?: string;
          limite?: number;
          usados?: number;
          vagas?: number;
          erros?: { linha: number; brinco: string; erro: string }[];
        };

        if (r.ok) {
          res.importados += Number(r.importados ?? envio.length);
          res.categoriasAjustadas += Number(r.categorias_ajustadas ?? 0);
          pendentes = aguardando;
          tentativa--; // andou: não gasta tentativa
          continue;
        }
        if (r.codigo === 'LIMITE_PLANO') {
          res.limitePlano = {
            limite: Number(r.limite ?? animalsLimit),
            usados: Number(r.usados ?? animalsAtuais),
            vagas: Number(r.vagas ?? 0),
          };
          res.naoProcessadas = pendentes.length + blocos.slice(b + 1).flat().length;
          break blocosLoop;
        }
        const erros = r.erros ?? [];
        if (erros.length === 0) {
          res.interrompidoPor = 'O servidor recusou o bloco sem informar o motivo.';
          res.naoProcessadas = pendentes.length + blocos.slice(b + 1).flat().length;
          break blocosLoop;
        }
        erros.forEach((e) => res.falhas.push({ linha: e.linha, brinco: e.brinco, erro: e.erro }));
        const linhasComErro = new Set(erros.map((e) => e.linha));
        pendentes = pendentes.filter((p) => !linhasComErro.has(p.linha));
      }
      // Sobrou algo depois das tentativas: conta como falha (não ficou gravado)
      pendentes.forEach((p) =>
        res.falhas.push({
          linha: p.linha,
          brinco: p.brinco,
          erro: 'Não foi gravada após várias tentativas.',
        })
      );
      processadas += tamanhoInicial;
      setProgresso({ feitas: processadas, total: linhasValidas.length });
    }

    setResultado(res);
    setEtapa('concluido');
    queryClient.invalidateQueries({ queryKey: ['report'] });
    if (res.importados > 0) {
      onImported(res.importados);
    }
  };

  const baixarRelatorio = () => {
    const linhas: ImportRowResult[] = validacao?.linhas ?? [];
    baixarArquivo(
      `importacao_rebanho_relatorio_${getTodayStr()}.csv`,
      relatorioErrosCsv(linhas, resultado?.falhas ?? [])
    );
  };

  const baixarModelo = () => baixarArquivo('modelo_importacao_rebanho.csv', modeloCsv(especieId));

  const fechar = () => {
    if (etapa === 'importando') {
      return; // não fecha no meio da gravação (use "Parar")
    }
    onClose();
  };

  const percentual =
    progresso.total > 0 ? Math.round((progresso.feitas / progresso.total) * 100) : 0;

  // ─── Rodapé por etapa ──────────────────────────────────────────────────────
  const rodape = (() => {
    if (etapa === 'importando') {
      return (
        <button
          type="button"
          className="glass-btn secondary"
          onClick={() => {
            pararRef.current = true;
          }}
        >
          Parar após este bloco
        </button>
      );
    }
    if (etapa === 'concluido') {
      return (
        <>
          {(resultado?.falhas.length ?? 0) + (validacao?.comErro ?? 0) > 0 && (
            <button type="button" className="glass-btn secondary" onClick={baixarRelatorio}>
              <Download size={16} /> Relatório de erros
            </button>
          )}
          <button type="button" className="primary-btn" onClick={onClose}>
            Fechar
          </button>
        </>
      );
    }
    if (etapa === 'preview') {
      return (
        <>
          <button
            type="button"
            className="glass-btn secondary"
            onClick={() => {
              setMatriz(null);
              setEtapa('upload');
            }}
          >
            Trocar arquivo
          </button>
          {(validacao?.comErro ?? 0) + (validacao?.comAviso ?? 0) > 0 && (
            <button type="button" className="glass-btn secondary" onClick={baixarRelatorio}>
              <Download size={16} /> Relatório
            </button>
          )}
          <button
            type="button"
            className="primary-btn"
            disabled={linhasValidas.length === 0 || !fazendaId || passaDoLimite}
            onClick={importar}
            style={{ opacity: linhasValidas.length === 0 || !fazendaId || passaDoLimite ? 0.5 : 1 }}
          >
            <Upload size={16} />
            {linhasValidas.length > 0
              ? concordar(`Importar ${linhasValidas.length.toLocaleString('pt-BR')} animal(is)`)
              : 'Nada a importar'}
          </button>
        </>
      );
    }
    return (
      <button type="button" className="glass-btn secondary" onClick={onClose}>
        Cancelar
      </button>
    );
  })();

  const colunas = [
    {
      header: 'Linha',
      accessor: (i: ImportRowResult & { id: number }) => String(i.linha),
      align: 'left' as const,
    },
    {
      header: 'Brinco',
      accessor: (i: ImportRowResult & { id: number }) => i.brinco || '—',
      align: 'left' as const,
    },
    {
      header: 'Situação',
      accessor: (i: ImportRowResult & { id: number }) => {
        if (i.erros.length > 0) {
          return (
            <span style={{ color: '#ef4444', fontSize: '12px' }}>
              <XCircle size={13} style={{ verticalAlign: '-2px' }} /> {i.erros.join(' ')}
            </span>
          );
        }
        if (i.avisos.length > 0) {
          return (
            <span style={{ color: '#b45309', fontSize: '12px' }}>
              <AlertTriangle size={13} style={{ verticalAlign: '-2px' }} /> {i.avisos.join(' ')}
            </span>
          );
        }
        return (
          <span style={{ color: '#10b981', fontSize: '12px' }}>
            <CheckCircle size={13} style={{ verticalAlign: '-2px' }} /> Pronta
          </span>
        );
      },
      align: 'left' as const,
    },
  ];

  return (
    <SidePanel
      size="xlarge"
      isOpen={isOpen}
      onClose={fechar}
      title="Importar rebanho"
      subtitle="Cadastre vários animais de uma vez a partir de uma planilha CSV ou Excel."
      icon={FileSpreadsheet}
      hideSubmit
      customFooter={rodape}
    >
      <div style={{ display: 'flex', flexDirection: 'column', gap: '18px' }}>
        {precisaEscolherFazenda &&
          farms.length > 1 &&
          etapa !== 'importando' &&
          etapa !== 'concluido' && (
            <div className="tauze-field-group">
              <label className="tauze-label">Fazenda de destino *</label>
              <select
                className="tauze-input"
                value={fazendaEscolhida}
                onChange={(e) => setFazendaEscolhida(e.target.value)}
              >
                <option value="">Selecione a fazenda…</option>
                {farms.map((f) => (
                  <option key={f.id} value={f.id}>
                    {f.name}
                  </option>
                ))}
              </select>
            </div>
          )}

        {etapa === 'upload' && (
          <>
            <div
              onDragOver={(e) => {
                e.preventDefault();
                setArrastando(true);
              }}
              onDragLeave={() => setArrastando(false)}
              onDrop={(e) => {
                e.preventDefault();
                setArrastando(false);
                abrirArquivo(e.dataTransfer.files?.[0]);
              }}
              style={{
                border: `2px dashed ${arrastando ? 'hsl(var(--brand))' : 'hsl(var(--border))'}`,
                borderRadius: '16px',
                padding: '32px 20px',
                textAlign: 'center',
                background: arrastando ? 'hsl(var(--brand) / 0.04)' : 'hsl(var(--bg-main))',
              }}
            >
              {lendo ? (
                <Loader2 size={28} className="animate-spin" />
              ) : (
                <Upload size={28} style={{ color: 'hsl(var(--brand))' }} />
              )}
              <p style={{ margin: '10px 0 4px', fontWeight: 700 }}>
                Arraste a planilha aqui ou escolha um arquivo
              </p>
              <p style={{ margin: '0 0 14px', fontSize: '12px', color: 'hsl(var(--text-muted))' }}>
                .csv ou .xlsx — até {IMPORT_MAX_ROWS.toLocaleString('pt-BR')} linhas e 10 MB
              </p>
              <input
                ref={inputRef}
                type="file"
                accept=".csv,.txt,.xlsx"
                hidden
                data-testid="import-file-input"
                onChange={(e) => abrirArquivo(e.target.files?.[0])}
              />
              <button
                type="button"
                className="primary-btn"
                onClick={() => inputRef.current?.click()}
                disabled={lendo}
              >
                <FileSpreadsheet size={16} /> Escolher arquivo
              </button>
            </div>

            {erroLeitura && (
              <div role="alert" style={{ color: '#ef4444', fontSize: '13px', fontWeight: 600 }}>
                {erroLeitura}
              </div>
            )}

            <div
              style={{
                padding: '14px 16px',
                borderRadius: '12px',
                border: '1px solid hsl(var(--border))',
                background: 'hsl(var(--bg-main))',
                fontSize: '12px',
                lineHeight: 1.6,
              }}
            >
              <div style={{ fontWeight: 700, marginBottom: '4px' }}>Colunas do modelo</div>
              <div style={{ color: 'hsl(var(--text-muted))' }}>{IMPORT_COLUMNS.join(' · ')}</div>
              <ul style={{ margin: '8px 0 10px 16px', padding: 0 }}>
                <li>Obrigatórias: brinco, sexo (M ou F) e raça.</li>
                <li>
                  Datas no formato DD/MM/AAAA. Peso em kg ({quantia(pesagemMinKg(especieId))} a
                  1500).
                </li>
                <li>
                  Lote e pasto pelo nome já cadastrado. Categoria é opcional: o sistema calcula por
                  idade, sexo e peso e ela acompanha o crescimento do animal.
                </li>
                <li>Formate a coluna brinco como texto para não perder zeros à esquerda.</li>
                <li>Os animais entram como ATIVO, na fazenda escolhida.</li>
              </ul>
              <button type="button" className="glass-btn secondary" onClick={baixarModelo}>
                <Download size={16} /> Baixar modelo (.csv)
              </button>
            </div>
          </>
        )}

        {etapa === 'preview' && (
          <>
            <div style={{ fontSize: '12px', color: 'hsl(var(--text-muted))' }}>
              Arquivo: <b>{nomeArquivo}</b>
            </div>

            {!validacao && (
              <div style={{ display: 'flex', gap: '8px', alignItems: 'center', fontSize: '13px' }}>
                <Loader2 size={16} className="animate-spin" />
                {fazendaId
                  ? 'Carregando lotes e pastos da fazenda…'
                  : 'Selecione a fazenda de destino.'}
              </div>
            )}

            {validacao && validacao.colunasFaltando.length > 0 && (
              <div role="alert" style={{ color: '#ef4444', fontSize: '13px', fontWeight: 600 }}>
                Faltam colunas obrigatórias na planilha: {validacao.colunasFaltando.join(', ')}.
                Baixe o modelo e confira o cabeçalho.
              </div>
            )}

            {validacao && validacao.colunasFaltando.length === 0 && (
              <>
                <div
                  style={{ display: 'grid', gridTemplateColumns: 'repeat(4, 1fr)', gap: '10px' }}
                >
                  {[
                    {
                      rotulo: 'Linhas lidas',
                      valor: validacao.total,
                      cor: 'hsl(var(--text-main))',
                    },
                    { rotulo: 'Prontas', valor: validacao.validas, cor: '#10b981' },
                    { rotulo: 'Com erro', valor: validacao.comErro, cor: '#ef4444' },
                    { rotulo: 'Com aviso', valor: validacao.comAviso, cor: '#b45309' },
                  ].map((k) => (
                    <div
                      key={k.rotulo}
                      style={{
                        padding: '12px',
                        borderRadius: '12px',
                        border: '1px solid hsl(var(--border))',
                        background: 'hsl(var(--bg-main))',
                        textAlign: 'center',
                      }}
                    >
                      <div style={{ fontSize: '22px', fontWeight: 800, color: k.cor }}>
                        {k.valor.toLocaleString('pt-BR')}
                      </div>
                      <div style={{ fontSize: '11px', color: 'hsl(var(--text-muted))' }}>
                        {k.rotulo}
                      </div>
                    </div>
                  ))}
                </div>

                {validacao.colunasIgnoradas.length > 0 && (
                  <div style={{ fontSize: '12px', color: 'hsl(var(--text-muted))' }}>
                    Colunas ignoradas (não fazem parte do modelo):{' '}
                    {validacao.colunasIgnoradas.join(', ')}.
                  </div>
                )}

                {validacao.comErro > 0 && linhasValidas.length > 0 && (
                  <div style={{ fontSize: '12px', color: '#b45309', fontWeight: 600 }}>
                    {concordar(
                      `${validacao.comErro.toLocaleString('pt-BR')} linha(s) com erro não serão importadas. Corrija a planilha e envie de novo, ou importe só as prontas.`
                    )}
                  </div>
                )}

                {passaDoLimite && (
                  <div
                    role="alert"
                    style={{
                      padding: '10px 12px',
                      borderRadius: '10px',
                      background: 'hsl(38 92% 50% / 0.1)',
                      border: '1px solid hsl(38 92% 50% / 0.3)',
                      fontSize: '12px',
                      fontWeight: 600,
                    }}
                  >
                    Seu plano permite {animalsLimit.toLocaleString('pt-BR')} animais e o rebanho já
                    tem {animalsAtuais.toLocaleString('pt-BR')}. Importar{' '}
                    {linhasValidas.length.toLocaleString('pt-BR')} passaria do limite: faça upgrade
                    do plano ou reduza a planilha.
                  </div>
                )}

                {semValor.length > 0 && (
                  <CampoValorImplantacao
                    id="import-valor-implantacao"
                    rotulo="Valor do animal na implantação (opcional)"
                    preco={valorPadrao.preco}
                    unidade={valorPadrao.unidade}
                    onChange={(preco, unidade) => setValorPadrao({ preco, unidade })}
                    ajuda={concordar(
                      `${semValor.length.toLocaleString('pt-BR')} linha(s) sem valor de compra: este preço vale para elas. Sem valor, a margem na venda aparece maior do que a real.${
                        valorPadrao.unidade === 'ARROBA' && semValorNemPeso > 0
                          ? ` ${semValorNemPeso.toLocaleString('pt-BR')} não têm peso e continuam sem valor.`
                          : ''
                      }`
                    )}
                  />
                )}

                <label
                  style={{ display: 'flex', gap: '8px', alignItems: 'center', fontSize: '12px' }}
                >
                  <input
                    type="checkbox"
                    style={{ width: 16, height: 16, flex: 'none' }}
                    checked={implantacao}
                    onChange={(e) => setImplantacao(e.target.checked)}
                  />
                  É o rebanho que a fazenda já tinha: entra como saldo de implantação, sem contar
                  como nascimento ou compra do período
                </label>

                {comCategoria > 0 && (
                  <label
                    style={{ display: 'flex', gap: '8px', alignItems: 'center', fontSize: '12px' }}
                  >
                    <input
                      type="checkbox"
                      style={{ width: 16, height: 16, flex: 'none' }}
                      checked={manterCategoria}
                      onChange={(e) => setManterCategoria(e.target.checked)}
                    />
                    Manter as categorias da planilha para sempre (sem marcar, elas acompanham a
                    idade e o peso do animal)
                  </label>
                )}

                <label
                  style={{ display: 'flex', gap: '8px', alignItems: 'center', fontSize: '12px' }}
                >
                  <input
                    type="checkbox"
                    style={{ width: 16, height: 16, flex: 'none' }}
                    checked={soComProblema}
                    onChange={(e) => setSoComProblema(e.target.checked)}
                  />
                  Mostrar só linhas com erro ou aviso
                </label>

                <ModernTable
                  data={linhasVisiveis}
                  columns={colunas}
                  hideHeader
                  itemsPerPage={10}
                  emptyState={
                    <div style={{ padding: '16px', fontSize: '13px' }}>
                      Nenhuma linha para mostrar.
                    </div>
                  }
                />
              </>
            )}
          </>
        )}

        {etapa === 'importando' && (
          <div style={{ display: 'flex', flexDirection: 'column', gap: '12px' }}>
            <div style={{ fontWeight: 700 }}>
              Importando… {progresso.feitas.toLocaleString('pt-BR')} de{' '}
              {quantos(progresso.total, 'linha', 'linhas')}
            </div>
            <div
              role="progressbar"
              aria-valuenow={percentual}
              aria-valuemin={0}
              aria-valuemax={100}
              style={{
                height: '10px',
                borderRadius: '6px',
                background: 'hsl(var(--border))',
                overflow: 'hidden',
              }}
            >
              <div
                style={{
                  width: `${percentual}%`,
                  height: '100%',
                  background: 'hsl(var(--brand))',
                  transition: 'width 0.3s',
                }}
              />
            </div>
            <div style={{ fontSize: '12px', color: 'hsl(var(--text-muted))' }}>
              Os animais são gravados em blocos de {IMPORT_BLOCK_SIZE}. Não feche esta tela.
            </div>
          </div>
        )}

        {etapa === 'concluido' && resultado && (
          <div style={{ display: 'flex', flexDirection: 'column', gap: '12px' }}>
            <div
              style={{
                padding: '16px',
                borderRadius: '12px',
                border: '1px solid hsl(var(--border))',
                background: 'hsl(var(--bg-main))',
              }}
            >
              <div style={{ fontSize: '18px', fontWeight: 800, color: '#10b981' }}>
                {concordar(
                  `${resultado.importados.toLocaleString('pt-BR')} animal(is) importado(s)`
                )}
              </div>
              {resultado.falhas.length > 0 && (
                <div style={{ color: '#ef4444', fontWeight: 600, marginTop: '4px' }}>
                  {concordar(
                    `${resultado.falhas.length.toLocaleString('pt-BR')} linha(s) não gravada(s) — veja o relatório.`
                  )}
                </div>
              )}
              {resultado.categoriasAjustadas > 0 && (
                <div style={{ fontSize: '12px', marginTop: '4px' }}>
                  {concordar(
                    `${resultado.categoriasAjustadas.toLocaleString('pt-BR')} animal(is) tiveram a categoria ajustada pela idade e pelo sexo.`
                  )}
                </div>
              )}
              {(validacao?.comErro ?? 0) > 0 && (
                <div style={{ fontSize: '12px', marginTop: '4px' }}>
                  {concordar(
                    `${validacao?.comErro.toLocaleString('pt-BR')} linha(s) já tinham erro na validação e ficaram de fora.`
                  )}
                </div>
              )}
            </div>

            {resultado.limitePlano && (
              <div
                role="alert"
                style={{
                  padding: '12px 14px',
                  borderRadius: '10px',
                  background: 'hsl(38 92% 50% / 0.1)',
                  border: '1px solid hsl(38 92% 50% / 0.3)',
                  fontSize: '13px',
                  lineHeight: 1.5,
                }}
              >
                <b>Limite do plano atingido.</b>
                {concordar(
                  ` Seu plano permite ${resultado.limitePlano.limite.toLocaleString('pt-BR')} animais e já há ${resultado.limitePlano.usados.toLocaleString('pt-BR')} cadastrados (${resultado.limitePlano.vagas.toLocaleString('pt-BR')} vaga(s)). ${resultado.naoProcessadas.toLocaleString('pt-BR')} linha(s) não foram importadas. Faça upgrade do plano para cadastrar o restante.`
                )}
              </div>
            )}

            {resultado.interrompidoPor && (
              <div role="alert" style={{ color: '#ef4444', fontSize: '13px', fontWeight: 600 }}>
                {resultado.interrompidoPor}{' '}
                {resultado.naoProcessadas > 0 &&
                  concordar(
                    `${resultado.naoProcessadas.toLocaleString('pt-BR')} linha(s) não foram processadas.`
                  )}
              </div>
            )}
          </div>
        )}
      </div>
    </SidePanel>
  );
};
