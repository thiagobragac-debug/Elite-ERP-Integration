import React from 'react';

interface SkeletonProps {
  width?: string | number;
  height?: string | number;
  circle?: boolean;
  className?: string;
  style?: React.CSSProperties;
}

export const Skeleton: React.FC<SkeletonProps> = ({
  width = '100%',
  height = '1rem',
  circle = false,
  className = '',
  style,
}) => {
  return (
    <div
      className={`skeleton-base ${className}`}
      style={{
        width: typeof width === 'number' ? `${width}px` : width,
        height: typeof height === 'number' ? `${height}px` : height,
        borderRadius: circle ? '50%' : 'var(--radius-md)',
        ...style,
      }}
    />
  );
};

export const TableSkeleton: React.FC = () => (
  <div className="premium-card" style={{ padding: '24px' }}>
    <div style={{ display: 'flex', justifyContent: 'space-between', marginBottom: '24px' }}>
      <Skeleton width="200px" height="32px" />
      <Skeleton width="120px" height="32px" />
    </div>
    {[...Array(5)].map((_, i) => (
      <div key={i} style={{ display: 'flex', gap: '16px', marginBottom: '16px' }}>
        <Skeleton height="48px" />
      </div>
    ))}
  </div>
);

export const KPISkeleton: React.FC = () => (
  <div className="tauze-kpi-card">
    <div className="kpi-topo">
      <Skeleton width={36} height={36} style={{ borderRadius: '12px' }} />
      <Skeleton width="50%" height={12} />
    </div>
    <div className="kpi-text-info">
      <Skeleton width="45%" height={28} />
      <Skeleton width="30%" height={12} />
    </div>
    <div className="kpi-footer-tauze">
      <Skeleton width="100%" height="auto" style={{ flex: 1 }} />
      <div className="kpi-datas">
        <Skeleton width="30%" height={10} />
      </div>
    </div>
  </div>
);
