import React, { useMemo, useState } from 'react';
import { ChevronRight } from 'lucide-react';
import { useQuery, useQueryClient } from '@tanstack/react-query';
import toast from 'react-hot-toast';
import { CampoNumero } from '../../../components/Form/CampoNumero';
import { DadosDaFicha } from '../../../components/Campo/DadosDaFicha';
import { MaisDados } from '../../../components/Campo/MaisDados';
import { PeDoCampo } from '../../../components/Campo/MolduraDoCampo';
import { useConfirm } from '../../../contexts/ConfirmContext';
import { useOfflineJobs } from '../../../contexts/OfflineJobsContext';
import { buscarDepositosDoCarrinho, buscarProdutosDoCarrinho } from '../../../lib/carrinhoCampo';
import { lerQuadroDoTrato } from '../../../lib/cochoOffline';
import { enviarTrato, mensagemErroTrato } from '../../../lib/enviarTrato';
import { faltaTratar, lotesDoTrato } from '../../../lib/hojeNoCampo';
import { chaveListaCampo, listaComCache } from '../../../lib/listaComCache';
import { fmtSalvoEm } from '../../../lib/offlineCache';
import { novaChave } from '../../../lib/offlineJobHandlers';
import { saldosDoDeposito } from '../../../lib/saldoCampo';
import {
  LISTAS_DO_TRATO,
  comTratosGuardados,
  dietaDeHoje,
  ehConsumoLivre,
  erroDoTrato,
  insumosEmFalta,
  montarTrato,
  tratoDaVez,
  type DietaDoCampo,
} from '../../../lib/tratoCampo';
import { hojeBrasilia } from '../../../utils/date';
import { desvioDoPrevisto, materiaSecaExcessiva } from '../../../utils/desvioTrato';
import { fatorKg } from '../../../utils/zootecnia';
import type { CochoLote } from '../../../utils/cocho';

interface Props {
  tenantId: string;
  fazendaId: string | null;
  applyFarmFilter: (query: any) => any;
  semSinal: boolean;
  /** 1: qual lote; 2: quantos quilos. */
  etapa: number;
  onEtapa: (n: number) => void;
  /** Depois de lançar, volta para os lotes: o próximo já está a um toque. */
  onLancado: () => void;
}

interface Produto {
  id: string;
  unidade?: string | null;
  peso_unitario_kg?: number | null;
}

const quilos = (v: number) => `${v.toLocaleString('pt-BR', { maximumFractionDigits: 1 })} kg`;
const agora = () => new Date().toTimeString().slice(0, 5);

async function carregar(t: string, fazenda: string | null, filtro: (q: any) => any) {
  const L = LISTAS_DO_TRATO;
  const [quadro, dietas, lotes, planos, depositos, produtos] = await Promise.all([
    lerQuadroDoTrato(t, fazenda, hojeBrasilia()),
    listaComCache(L.dietas.chave(t, fazenda), () => L.dietas.buscar(t, filtro)),
    listaComCache(L.lotes.chave(t, fazenda), () => L.lotes.buscar(t, filtro)),
    listaComCache(L.planos.chave(t, fazenda), () => L.planos.buscar(t, filtro)),
    listaComCache<{ id: string; nome: string }>(
      chaveListaCampo('carrinho_depositos', t, fazenda),
      () => buscarDepositosDoCarrinho(filtro, t)
    ),
    listaComCache<Produto>(
      chaveListaCampo('carrinho_produtos', t, 'bovinocultura_nutricao', 'consumption'),
      () => buscarProdutosDoCarrinho(t, 'bovinocultura_nutricao', 'consumption')
    ),
  ]);
  return {
    quadro: quadro?.quadro ?? null,
    salvoEm: quadro?.salvoEm ?? null,
    dietas: dietas.data ?? [],
    dietaPorLote: Object.fromEntries((lotes.data ?? []).map((l) => [l.id, l.dieta_id])),
    planos: planos.data ?? [],
    depositos: depositos.data ?? [],
    fatores: Object.fromEntries(
      (produtos.data ?? []).map((p) => [p.id, fatorKg(p.unidade, p.peso_unitario_kg)])
    ) as Record<string, number | null>,
  };
}
type Dados = Awaited<ReturnType<typeof carregar>>;

/** Trato: toca no lote, digita os quilos e lança. Baixa o estoque como a planilha da Nutrição. */
export const CampoTrato: React.FC<Props> = ({
  tenantId,
  fazendaId,
  applyFarmFilter,
  semSinal,
  etapa,
  onEtapa,
  onLancado,
}) => {
  const queryClient = useQueryClient();
  const { jobs } = useOfflineJobs();
  const [loteId, setLoteId] = useState('');
  const chaveDaConsulta = ['campoTrato', tenantId, fazendaId, semSinal];
  const { data: dados, isLoading } = useQuery({
    queryKey: chaveDaConsulta,
    queryFn: () => carregar(tenantId, fazendaId, applyFarmFilter),
    // sem sinal a consulta também roda: ela lê a cópia do aparelho
    networkMode: 'always',
    staleTime: 0,
    refetchOnWindowFocus: false,
  });
  const quadro = useMemo(
    () => (dados?.quadro ? comTratosGuardados(dados.quadro, jobs) : null),
    [dados, jobs]
  );
  // o depósito vale para os próximos lotes e para a próxima vez neste aparelho
  const guardado = `tauze:trato-deposito:${tenantId}:${fazendaId ?? '-'}`;
  const [depositoTocado, setDeposito] = useState(() => localStorage.getItem(guardado) ?? '');
  const depositos = dados?.depositos ?? [];
  const depositoId = depositos.some((d) => d.id === depositoTocado)
    ? depositoTocado
    : depositos.length === 1
      ? depositos[0].id
      : '';

  // quem ainda não recebeu o trato de hoje vem primeiro; lote só de pasto fica depois
  const porTratar = new Set(lotesDoTrato(quadro?.lotes ?? []).filter(faltaTratar));
  const lotes = (quadro?.lotes ?? [])
    .filter((l) => l.cabecas > 0)
    .sort((a, b) => Number(porTratar.has(b)) - Number(porTratar.has(a)));
  const lote = lotes.find((l) => l.lote_id === loteId);
  const dietaDo = (l: CochoLote) => {
    const id = dietaDeHoje(
      l.lote_id,
      hojeBrasilia(),
      dados?.planos ?? [],
      dados?.dietaPorLote[l.lote_id] ?? l.base?.dieta_id
    );
    return dados?.dietas.find((d) => d.id === id) ?? null;
  };

  if (etapa >= 2 && lote && dados) {
    return (
      <TratoDoLote
        key={`${lote.lote_id}:${lote.hoje.numeros.length}`}
        tenantId={tenantId}
        fazendaId={fazendaId}
        lote={lote}
        dietaInicial={dietaDo(lote)}
        dados={dados}
        depositoId={depositoId}
        onDeposito={(id) => {
          setDeposito(id);
          localStorage.setItem(guardado, id);
        }}
        semSinal={semSinal}
        onLancado={() => {
          ['campoTrato', 'cochoDia', 'tratos'].forEach((k) =>
            queryClient.invalidateQueries({ queryKey: [k] })
          );
          onLancado();
        }}
      />
    );
  }

  const comTrato = lotes.filter((l) => l.hoje.numeros.length > 0).length;
  let texto: string | null = null;
  if (isLoading) {
    texto = 'Carregando os lotes…';
  } else if (!quadro) {
    texto =
      'Sem sinal e os lotes ainda não foram guardados neste aparelho. Abra o sistema num lugar com sinal: eles são guardados sozinhos.';
  } else if (lotes.length === 0) {
    texto = 'Nenhum lote com animais.';
  } else if (dados?.salvoEm) {
    texto = `Sem sinal: usando os lotes guardados em ${fmtSalvoEm(dados.salvoEm)}.`;
  }
  return (
    <div className="campo-form campo-painel" data-escolha>
      <div className="campo-ficha">
        <h2 className="campo-pergunta">Qual lote?</h2>
        {texto && <p className="campo-aviso">{texto}</p>}
        {quadro && lotes.length > 0 && (
          <DadosDaFicha
            dados={[
              { nome: 'Lotes com animais', valor: String(lotes.length) },
              { nome: 'Já tratados hoje', valor: String(comTrato) },
            ]}
          />
        )}
      </div>
      <div className="campo-lado">
        <ul className="campo-animais">
          {lotes.map((l) => {
            const dieta = dietaDo(l);
            const { numero, noDia, previstoKg } = tratoDaVez(l, dieta);
            const feitos = l.hoje.numeros.length;
            let situacao = `trato ${numero} de ${noDia}${previstoKg ? `, ${quilos(previstoKg)}` : ''}`;
            if (feitos > 0 && feitos >= (Number(l.base?.tratos_no_dia) || 1)) {
              situacao = feitos === 1 ? '1 trato feito hoje' : `${feitos} tratos feitos hoje`;
            } else if (ehConsumoLivre(dieta)) {
              situacao = dieta!.nome;
            }
            return (
              <li key={l.lote_id}>
                <button
                  type="button"
                  onClick={() => {
                    setLoteId(l.lote_id);
                    onEtapa(2);
                  }}
                >
                  {l.nome}
                  <small>{situacao}</small>
                  <ChevronRight size={18} aria-hidden="true" />
                </button>
              </li>
            );
          })}
        </ul>
      </div>
    </div>
  );
};

const TratoDoLote: React.FC<{
  tenantId: string;
  fazendaId: string | null;
  lote: CochoLote;
  dietaInicial: DietaDoCampo | null;
  dados: Dados;
  depositoId: string;
  onDeposito: (id: string) => void;
  semSinal: boolean;
  onLancado: () => void;
}> = ({
  tenantId,
  fazendaId,
  lote,
  dietaInicial,
  dados,
  depositoId,
  onDeposito,
  semSinal,
  onLancado,
}) => {
  const { confirm } = useConfirm();
  const [tentativa] = useState(novaChave);
  const [horario] = useState(agora);
  const [kg, setKg] = useState('');
  const [dietaId, setDietaId] = useState(dietaInicial?.id ?? '');
  const [tratosPorDia, setTratosPorDia] = useState<number | undefined>();
  const [observacao, setObservacao] = useState('');
  const [salvando, setSalvando] = useState(false);

  const dieta = dados.dietas.find((d) => d.id === dietaId) ?? null;
  const deposito = dados.depositos.find((d) => d.id === depositoId);
  const livre = ehConsumoLivre(dieta);
  const { numero, noDia, previstoKg } = tratoDaVez(lote, dieta, tratosPorDia);

  // sem digitar, vale o previsto: o botão do pé diz quantos quilos vão ser lançados
  const doPrevisto = kg === '' && !!previstoKg;
  const quantos = doPrevisto ? Number(previstoKg) : Number(kg);

  const conferir = async (): Promise<boolean> => {
    const ids = [
      ...new Set((dieta!.ingredientes ?? []).flatMap((c) => (c.produto_id ? [c.produto_id] : []))),
    ];
    const { saldos, salvoEm } = await saldosDoDeposito(tenantId, depositoId, ids);
    const falta = insumosEmFalta(dieta!, quantos, saldos, dados.fatores);
    if (falta.length > 0) {
      const lista = falta
        .map((f) => `${f.nome}: precisa de ${quilos(f.precisaKg)}, tem ${quilos(f.saldoKg)}`)
        .join('; ');
      if (!salvoEm && !semSinal) {
        toast.error(`Falta no depósito. ${lista}.`, { duration: 9000 });
        return false;
      }
      // o saldo guardado pode estar velho: avisa, e o servidor confere quando o trato subir
      if (
        !(await confirm({
          title: 'Pode faltar no depósito',
          description: `Pelo saldo guardado neste aparelho: ${lista}. Se faltar mesmo, o trato volta recusado quando houver sinal.`,
          confirmText: 'Lançar mesmo assim',
        }))
      ) {
        return false;
      }
    }
    return true;
  };

  const salvar = async () => {
    const erro = erroDoTrato({ lote, dieta, depositoId, kg: quantos, data: hojeBrasilia() });
    if (erro) {
      toast.error(erro);
      return;
    }
    setSalvando(true);
    try {
      if (!(await conferir())) {
        return;
      }
      const trato = montarTrato({
        lote,
        dieta: dieta!,
        depositoId,
        kg: quantos,
        data: hojeBrasilia(),
        horario,
        observacao,
        tratosPorDia,
      });
      const desvio = desvioDoPrevisto(trato);
      const ms = materiaSecaExcessiva({
        kg: quantos,
        percentualMs: dieta!.percentual_ms,
        cabecas: lote.cabecas,
        pesoMedio: lote.peso_medio,
      });
      if (desvio !== null || ms !== null) {
        const motivos = [
          desvio !== null &&
            `${quilos(quantos)} é ${Math.round(Math.abs(desvio) * 100)}% ${desvio > 0 ? 'a mais' : 'a menos'} que o previsto (${quilos(trato.previsto_kg!)}).`,
          ms !== null &&
            `Dá ${ms.toLocaleString('pt-BR')}% do peso vivo em matéria seca, mais do que o animal costuma comer.`,
        ].filter(Boolean);
        if (
          !(await confirm({
            title: 'Confira os quilos',
            description: motivos.join(' '),
            confirmText: 'Lançar mesmo assim',
          }))
        ) {
          return;
        }
      }
      const r = await enviarTrato(
        [
          {
            ...trato,
            ...(desvio === null ? {} : { confirmar_desvio: true }),
            ...(ms === null ? {} : { confirmar_ms: true }),
          },
        ],
        {
          tenantId,
          fazendaId,
          tentativa,
          confirmarDesvio: (mensagem) =>
            confirm({
              title: 'Trato fora do esperado',
              description: mensagem,
              confirmText: 'Lançar mesmo assim',
            }),
        }
      );
      let texto = `Trato lançado: ${lote.nome}, ${quilos(quantos)}.`;
      if (r?.queued) {
        texto = 'Guardado neste aparelho: será enviado quando houver sinal.';
      } else if (r?.duplicado) {
        texto = 'Este trato já havia sido lançado. O estoque não baixou de novo.';
      }
      toast.success(texto);
      onLancado();
    } catch (e: any) {
      toast.error(mensagemErroTrato(e), { duration: 9000 });
    } finally {
      setSalvando(false);
    }
  };

  return (
    <form
      className="campo-form campo-painel"
      data-com-mais
      onSubmit={(e) => {
        e.preventDefault();
        void salvar();
      }}
    >
      <div className="campo-ficha">
        <p className="campo-resumo campo-so-celular">
          <strong>{lote.nome}</strong>, {lote.cabecas.toLocaleString('pt-BR')} cab.
          {!livre && `, trato ${numero} de ${noDia}`}
        </p>
        <h2 className="campo-quem campo-so-largo">{lote.nome}</h2>
        <DadosDaFicha
          dados={[
            { nome: 'Cabeças', valor: lote.cabecas.toLocaleString('pt-BR') },
            !livre && { nome: 'Trato', valor: `${numero} de ${noDia}` },
            !!previstoKg && { nome: 'Previsto', valor: quilos(previstoKg) },
            quantos > 0 && {
              nome: 'Por cabeça',
              valor: `${(quantos / lote.cabecas).toLocaleString('pt-BR', { maximumFractionDigits: 2 })} kg`,
            },
          ]}
        />
      </div>
      <div className="campo-acao" data-numero>
        <label>
          Quilos no cocho
          <CampoNumero
            casas={1}
            className="tauze-input campo-peso"
            placeholder={previstoKg ? previstoKg.toLocaleString('pt-BR') : undefined}
            value={kg}
            onChange={(e) => setKg(e.target.value)}
          />
        </label>
      </div>
      <div className="campo-ficha campo-mais">
        <MaisDados
          resumo={[
            dieta?.nome ?? 'Sem dieta',
            deposito ? `sai de ${deposito.nome}` : 'sem depósito',
            observacao.trim() && 'com observação',
          ]
            .filter(Boolean)
            .join(', ')}
          abrir={!dieta || !deposito}
        >
          <label>
            Dieta
            <select
              className="tauze-input"
              value={dietaId}
              onChange={(e) => setDietaId(e.target.value)}
            >
              <option value="">Escolha a dieta</option>
              {dados.dietas.map((d) => (
                <option key={d.id} value={d.id}>
                  {d.nome}
                </option>
              ))}
            </select>
          </label>
          {dietaInicial && dieta && dieta.id !== dietaInicial.id && (
            <p className="campo-aviso" data-atencao>
              Hoje este lote come {dietaInicial.nome}.
            </p>
          )}
          <label>
            Sai do depósito
            <select
              className="tauze-input"
              value={depositoId}
              onChange={(e) => onDeposito(e.target.value)}
            >
              <option value="">Escolha o depósito</option>
              {dados.depositos.map((d) => (
                <option key={d.id} value={d.id}>
                  {d.nome}
                </option>
              ))}
            </select>
          </label>
          {!livre && (
            <label>
              Quantos tratos por dia?
              <select
                className="tauze-input"
                value={noDia}
                onChange={(e) => setTratosPorDia(Number(e.target.value))}
              >
                {[1, 2, 3, 4, 5, 6]
                  .filter((n) => n >= numero)
                  .map((n) => (
                    <option key={n}>{n}</option>
                  ))}
              </select>
            </label>
          )}
          <label>
            Observação
            <input
              className="tauze-input"
              value={observacao}
              onChange={(e) => setObservacao(e.target.value)}
            />
          </label>
        </MaisDados>
      </div>
      <PeDoCampo>
        <button type="submit" className="primary-btn" disabled={salvando}>
          {salvando
            ? 'Salvando…'
            : doPrevisto
              ? `Lançar ${quilos(quantos)} (previsto)`
              : 'Lançar trato'}
        </button>
      </PeDoCampo>
    </form>
  );
};
