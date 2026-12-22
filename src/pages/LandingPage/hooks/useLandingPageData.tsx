import { useState, useEffect } from 'react';
import { supabase } from '../../../lib/supabase';

/** rótulo, valor, variação, alta?, fonte/praça/data (dica ao passar o mouse). */
export type ItemTicker = [string, string, string, boolean, string];

export function useLandingPageData() {
  const [scrolled, setScrolled] = useState(false);
  const [activeTab, setActiveTab] = useState(0);
  const [faqOpen, setFaqOpen] = useState<number | null>(null);
  const [weighing, setWeighing] = useState(false);
  const [weight, setWeight] = useState(482.4);
  const [purchaseStep, setPurchaseStep] = useState(0);
  const [fuelPct, setFuelPct] = useState(78);

  const [plans, setPlans] = useState<any[]>([]);
  const [loadingPlans, setLoadingPlans] = useState(true);
  const [activeCampaign, setActiveCampaign] = useState<any>(null);

  // Faixa de cotações: só dado real. Sem dado, a faixa some (nunca valor fixo no código).
  const [tickerData, setTickerData] = useState<ItemTicker[]>([]);

  const fmtVar = (pct: number) => `${pct >= 0 ? '+' : ''}${pct.toFixed(2).replace('.', ',')}%`;
  const fmtBRL = (n: number) =>
    `R$ ${n.toLocaleString('pt-BR', { minimumFractionDigits: 2, maximumFractionDigits: 2 })}`;
  const dataCurta = (iso: string) => {
    const [, m, d] = String(iso).slice(0, 10).split('-');
    return `${d}/${m}`;
  };

  const fetchRealTimeTicker = async () => {
    const itens: ItemTicker[] = [];

    // Cotações CEPEA (mesma fonte do módulo Mercado), via função pública sem dados de cliente.
    try {
      const { data, error } = await supabase.rpc('get_cotacoes_publicas');
      if (!error && Array.isArray(data)) {
        const rotulos: Record<string, [string, string, string]> = {
          boi_gordo_cepea: ['BOI GORDO CEPEA/SP', '/@', 'praça São Paulo, @ de 15 kg de carcaça'],
          milho_cepea: ['MILHO CEPEA', '/sc', 'praça Campinas/SP, saca de 60 kg'],
          bezerro_ms_cepea: ['BEZERRO CEPEA/MS', '/cab', 'praça Mato Grosso do Sul, por cabeça'],
        };
        for (const r of data as Array<{
          indicator: string;
          data: string;
          valor: number;
          valor_anterior: number | null;
        }>) {
          const rot = rotulos[r.indicator];
          if (!rot) {
            continue;
          }
          const valor = Number(r.valor);
          const ant = r.valor_anterior != null ? Number(r.valor_anterior) : null;
          const pct = ant && ant > 0 ? ((valor - ant) / ant) * 100 : null;
          itens.push([
            `${rot[0]} (${dataCurta(r.data)})`,
            `${fmtBRL(valor)}${rot[1]}`,
            pct === null ? '' : fmtVar(pct),
            pct === null ? true : pct >= 0,
            `Fonte: CEPEA/Esalq, ${rot[2]}. Data: ${String(r.data).slice(0, 10).split('-').reverse().join('/')}`,
          ]);
        }
      }
    } catch {
      // sem cotação CEPEA: segue só com o câmbio
    }

    // Câmbio (AwesomeAPI, aceita chamada direta do navegador).
    const cambio = await Promise.all(
      (
        [
          ['USD-BRL', 'USDBRL', 'DÓLAR COMERCIAL'],
          ['EUR-BRL', 'EURBRL', 'EURO COMERCIAL'],
        ] as const
      ).map(async ([par, chave, rot]): Promise<ItemTicker | null> => {
        try {
          const res = await fetch(`https://economia.awesomeapi.com.br/last/${par}`);
          if (!res.ok) {
            return null;
          }
          const q = (await res.json())?.[chave];
          if (!q) {
            return null;
          }
          const pct = parseFloat(q.pctChange);
          const fonte = `Fonte: AwesomeAPI (câmbio comercial). Data: ${new Date().toLocaleDateString('pt-BR')}`;
          return [rot, fmtBRL(parseFloat(q.bid)), fmtVar(pct), pct >= 0, fonte];
        } catch {
          return null; // câmbio indisponível: não mostra
        }
      })
    );
    itens.push(...cambio.filter((c): c is ItemTicker => c !== null));

    setTickerData(itens);
  };

  useEffect(() => {
    const fetchSaaSPlans = async () => {
      try {
        setLoadingPlans(true);
        const { data, error } = await supabase
          .from('saas_plans')
          .select('*')
          .eq('is_public', true)
          .order('price', { ascending: true });

        // Campanha anunciada: só a que desconta para qualquer visitante (sem cupom e dentro do limite de resgates).
        // Vem de uma função do banco: a tabela não é lida pelo visitante porque guarda os códigos de cupom.
        const { data: campaignData } = await supabase.rpc('fn_saas_campanha_publica');

        if (campaignData && campaignData.length > 0) {
          setActiveCampaign(campaignData[0]);
        }

        if (error) {
          throw error;
        }

        if (data && data.length > 0) {
          const mappedPlans = data.map((p: any) => {
            const numPrice = Number(p.price) || 0;
            return {
              id: p.id,
              name: p.name || 'Sem Nome',
              price: numPrice,
              // sem valor inventado: limite não cadastrado = a linha não aparece no card do plano
              usersLimit: p.users_limit || p.usersLimit || null,
              animalsLimit: p.animals_limit || p.animalsLimit || null,
              farmsLimit: p.farms_limit || null,
              storageLimit: p.storage_gb || p.storageLimit || null,
              features: Array.isArray(p.features)
                ? p.features
                : p.features
                  ? p.features.split('\n')
                  : [],
              // destaque vem do cadastro do plano (is_featured), não do nome
              isPopular: p.is_featured === true,
            };
          });
          const publicPlans = mappedPlans.filter(
            (p: any) =>
              p.price > 0 &&
              !p.name.toLowerCase().includes('free') &&
              !p.name.toLowerCase().includes('gratis') &&
              !p.name.toLowerCase().includes('gratuito')
          );
          setPlans(publicPlans);
        } else {
          setPlans([]);
        }
      } catch (err) {
        console.error('Erro ao buscar planos saas_plans:', err);
        setPlans([]);
      } finally {
        setLoadingPlans(false);
      }
    };

    fetchSaaSPlans();
  }, []);

  useEffect(() => {
    queueMicrotask(() => fetchRealTimeTicker());
    const interval = setInterval(fetchRealTimeTicker, 15 * 60 * 1000);
    return () => clearInterval(interval);
  }, []);

  useEffect(() => {
    const onScroll = () => setScrolled(window.scrollY > 50);
    window.addEventListener('scroll', onScroll);
    return () => window.removeEventListener('scroll', onScroll);
  }, []);

  useEffect(() => {
    const t = setInterval(() => setFuelPct((p) => (p <= 20 ? 95 : p - 1)), 4000);
    return () => clearInterval(t);
  }, []);

  const handleWeigh = () => {
    if (weighing) {
      return;
    }
    setWeighing(true);
    const target = 524.8;
    let v = weight;
    const t = setInterval(() => {
      v = v + (target - v) * 0.4;
      setWeight(parseFloat(v.toFixed(1)));
      if (Math.abs(target - v) < 0.2) {
        setWeight(target);
        clearInterval(t);
        setWeighing(false);
      }
    }, 80);
  };

  return {
    scrolled,
    activeTab,
    setActiveTab,
    faqOpen,
    setFaqOpen,
    weighing,
    setWeighing,
    weight,
    setWeight,
    purchaseStep,
    setPurchaseStep,
    fuelPct,
    setFuelPct,
    plans,
    loadingPlans,
    activeCampaign,
    tickerData,
    handleWeigh,
  };
}
