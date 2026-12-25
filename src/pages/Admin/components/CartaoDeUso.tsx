import React from 'react';
import { type LucideIcon } from 'lucide-react';
import { TauzeStatCard } from '../../../components/Cards/TauzeStatCard';

/** Uso × limite do plano. Limite 0 = o plano não limita; a partir de 90% avisa (D-09). */
export const CartaoDeUso: React.FC<{
  label: string;
  usado: number;
  limite: number;
  icon: LucideIcon;
  unidade: string;
  /** Texto do usado quando a unidade dele não é a do limite (arquivos: KB/MB contra GB). */
  textoUsado?: string;
  /** A consulta falhou: mostra que não há número, em vez de um zero falso. */
  indisponivel?: boolean;
  /** Ainda não chegou: sem isto a tela dizia "0, Sem limite no plano" até o servidor responder. */
  carregando?: boolean;
  /** Há uso, mas o plano não inclui: aqui o limite 0 não é "sem limite". */
  foraDoPlano?: boolean;
}> = ({
  label,
  usado,
  limite,
  icon,
  unidade,
  textoUsado,
  indisponivel,
  carregando,
  foraDoPlano,
}) => {
  if (carregando) {
    return <TauzeStatCard label={label} value="" icon={icon} color="#94a3b8" loading />;
  }
  if (indisponivel) {
    return (
      <TauzeStatCard
        label={label}
        value="—"
        change="Não foi possível medir agora"
        trend="neutral"
        icon={icon}
        color="#94a3b8"
        periodLabel="Limite do plano"
        progress={0}
        sparkline={[]}
      />
    );
  }
  const pct = foraDoPlano ? 100 : limite > 0 ? Math.round((usado / limite) * 100) : 0;
  const texto = textoUsado ?? `${usado}${unidade}`;
  return (
    <TauzeStatCard
      label={label}
      value={limite > 0 ? `${texto}/${limite}${unidade}` : texto}
      change={
        foraDoPlano
          ? 'Fora do seu plano'
          : limite <= 0
            ? 'Sem limite no plano'
            : pct >= 100
              ? 'Limite atingido: suba de plano para cadastrar mais'
              : pct >= 90
                ? `${pct}% do limite: perto de acabar`
                : `${pct}% do limite`
      }
      trend={pct >= 90 ? 'down' : 'neutral'}
      icon={icon}
      color={pct >= 90 ? '#ef4444' : '#10b981'}
      periodLabel="Limite do plano"
      progress={Math.min(100, pct)}
      sparkline={[]}
    />
  );
};
