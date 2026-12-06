-- 226: infraestructura privada, sin modificar obligaciones existentes.
-- Las operaciones de prepago se habilitaran mediante RPC autorizadas en una fase posterior.
SET LOCAL lock_timeout = '5s';

CREATE TABLE sgi_finanzas_privado.pag_politicas_prepago_v1 (
    codigo text PRIMARY KEY,
    estado text NOT NULL DEFAULT 'BORRADOR' CHECK (estado IN ('BORRADOR','APROBADA','RETIRADA')),
    reglas jsonb NOT NULL CHECK (jsonb_typeof(reglas) = 'object'),
    referencia_aprobacion text,
    aprobado_por bigint REFERENCES public.seg_usuarios(id_usuario),
    aprobado_en timestamptz,
    creado_en timestamptz NOT NULL DEFAULT now(),
    CHECK (estado <> 'APROBADA' OR
        (referencia_aprobacion IS NOT NULL AND length(btrim(referencia_aprobacion)) > 0
         AND aprobado_por IS NOT NULL AND aprobado_en IS NOT NULL))
);

INSERT INTO sgi_finanzas_privado.pag_politicas_prepago_v1(codigo, reglas)
VALUES ('PROPUESTA_V1', jsonb_build_object(
    'devengo', 'PRORRATA_DIAS_PERIODO_POR_VALIDAR',
    'fechaEfectiva', 'FECHA_ABONO_BANCARIO_VERIFICADA',
    'imputacion', 'VENCIDOS_E_INTERES_DEVENGADO_ANTES_DE_CAPITAL_POR_VALIDAR',
    'anticiposPrevios', 'RECONCILIAR_ANTES_DE_RECALCULAR',
    'penalidadPrepago', 0,
    'redondeo', 'HALF_UP_2_AJUSTE_ULTIMA_CUOTA',
    'tasa', 'SNAPSHOT_CONTRACTUAL',
    'activacion', 'REQUIERE_APROBACION_CONTRACTUAL_E_INTEGRACION'
));

CREATE TABLE sgi_finanzas_privado.pag_solicitudes_prepago_v1 (
    id_solicitud uuid PRIMARY KEY,
    id_venta bigint NOT NULL,
    id_plan_origen bigint NOT NULL,
    id_moneda integer NOT NULL,
    id_actor bigint NOT NULL REFERENCES public.seg_usuarios(id_usuario),
    codigo_politica text NOT NULL REFERENCES sgi_finanzas_privado.pag_politicas_prepago_v1(codigo),
    politica_snapshot jsonb NOT NULL CHECK (jsonb_typeof(politica_snapshot) = 'object'),
    modalidad text NOT NULL CHECK (modalidad IN ('REDUCIR_PLAZO','REDUCIR_CUOTA','LIQUIDACION_TOTAL')),
    estado text NOT NULL DEFAULT 'SIMULADA' CHECK (estado IN
        ('SIMULADA','CONFORME','EN_REVISION','OBSERVADA','RECHAZADA','APLICADA','REVERTIDA','EXPIRADA')),
    fecha_corte date NOT NULL,
    monto_declarado numeric(14,2) NOT NULL CHECK (monto_declarado > 0),
    capital_antes numeric(14,2) NOT NULL CHECK (capital_antes > 0),
    capital_extraordinario numeric(14,2) NOT NULL CHECK (capital_extraordinario > 0),
    monto_obligaciones_previas numeric(14,2) NOT NULL DEFAULT 0 CHECK (monto_obligaciones_previas >= 0),
    interes_devengado numeric(14,2) NOT NULL DEFAULT 0 CHECK (interes_devengado >= 0),
    simulacion jsonb NOT NULL CHECK (jsonb_typeof(simulacion) = 'object'),
    conformidad_en timestamptz,
    id_pago bigint UNIQUE,
    creado_en timestamptz NOT NULL DEFAULT now(),
    actualizado_en timestamptz NOT NULL DEFAULT now(),
    FOREIGN KEY (id_plan_origen,id_venta,id_moneda)
        REFERENCES public.pag_planes_pago(id_plan_pago,id_venta,id_moneda),
    FOREIGN KEY (id_pago,id_plan_origen) REFERENCES public.pag_pagos(id_pago,id_plan_pago),
    UNIQUE (id_solicitud,id_plan_origen,id_venta,id_moneda),
    CHECK (capital_extraordinario <= capital_antes),
    CHECK (monto_declarado = capital_extraordinario + monto_obligaciones_previas + interes_devengado),
    CHECK ((modalidad = 'LIQUIDACION_TOTAL') = (capital_extraordinario = capital_antes)),
    CHECK (estado NOT IN ('CONFORME','EN_REVISION','OBSERVADA','APLICADA','REVERTIDA')
        OR conformidad_en IS NOT NULL),
    CHECK (estado NOT IN ('APLICADA','REVERTIDA') OR id_pago IS NOT NULL)
);
CREATE INDEX ix_prepago_venta_plan_v1 ON sgi_finanzas_privado.pag_solicitudes_prepago_v1(id_venta,id_plan_origen);
CREATE INDEX ix_prepago_actor_v1 ON sgi_finanzas_privado.pag_solicitudes_prepago_v1(id_actor);
CREATE INDEX ix_prepago_politica_v1 ON sgi_finanzas_privado.pag_solicitudes_prepago_v1(codigo_politica);

-- El capital contractual original sigue intacto. El capital de apertura de una
-- version recalculada vive en una extension privada, no en el precio/inicial.
CREATE TABLE sgi_finanzas_privado.pag_versiones_prepago_v1 (
    id_plan_nuevo bigint PRIMARY KEY,
    id_plan_anterior bigint NOT NULL,
    id_venta bigint NOT NULL,
    id_moneda integer NOT NULL,
    id_solicitud uuid NOT NULL UNIQUE,
    capital_apertura numeric(14,2) NOT NULL CHECK (capital_apertura > 0),
    interes_futuro numeric(14,2) NOT NULL CHECK (interes_futuro >= 0),
    fecha_efectiva date NOT NULL,
    creado_en timestamptz NOT NULL DEFAULT now(),
    FOREIGN KEY (id_plan_nuevo,id_venta,id_moneda)
        REFERENCES public.pag_planes_pago(id_plan_pago,id_venta,id_moneda),
    FOREIGN KEY (id_plan_anterior,id_venta,id_moneda)
        REFERENCES public.pag_planes_pago(id_plan_pago,id_venta,id_moneda),
    FOREIGN KEY (id_solicitud,id_plan_anterior,id_venta,id_moneda)
        REFERENCES sgi_finanzas_privado.pag_solicitudes_prepago_v1(id_solicitud,id_plan_origen,id_venta,id_moneda),
    CHECK (id_plan_nuevo <> id_plan_anterior)
);
CREATE INDEX ix_version_prepago_anterior_v1 ON sgi_finanzas_privado.pag_versiones_prepago_v1(id_plan_anterior,id_venta,id_moneda);

CREATE TABLE sgi_finanzas_privado.pag_eventos_prepago_v1 (
    id_evento uuid PRIMARY KEY,
    id_solicitud uuid NOT NULL REFERENCES sgi_finanzas_privado.pag_solicitudes_prepago_v1(id_solicitud),
    id_actor bigint NOT NULL REFERENCES public.seg_usuarios(id_usuario),
    tipo text NOT NULL CHECK (tipo IN ('SIMULACION','CONFORMIDAD','REVISION','OBSERVACION',
        'RECHAZO','APLICACION','REVERSION','EXPIRACION')),
    detalle jsonb NOT NULL CHECK (jsonb_typeof(detalle) = 'object'),
    creado_en timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX ix_evento_prepago_solicitud_v1 ON sgi_finanzas_privado.pag_eventos_prepago_v1(id_solicitud,creado_en);
CREATE INDEX ix_evento_prepago_actor_v1 ON sgi_finanzas_privado.pag_eventos_prepago_v1(id_actor);

ALTER TABLE sgi_finanzas_privado.pag_politicas_prepago_v1 ENABLE ROW LEVEL SECURITY;
ALTER TABLE sgi_finanzas_privado.pag_solicitudes_prepago_v1 ENABLE ROW LEVEL SECURITY;
ALTER TABLE sgi_finanzas_privado.pag_versiones_prepago_v1 ENABLE ROW LEVEL SECURITY;
ALTER TABLE sgi_finanzas_privado.pag_eventos_prepago_v1 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE sgi_finanzas_privado.pag_politicas_prepago_v1,
    sgi_finanzas_privado.pag_solicitudes_prepago_v1,
    sgi_finanzas_privado.pag_versiones_prepago_v1,
    sgi_finanzas_privado.pag_eventos_prepago_v1
FROM PUBLIC, anon, authenticated, service_role, sigi_app_user, sgi_backend_user;

-- Calculo ilustrativo de devengo lineal entre dos fechas contractuales.
-- No es una RPC de negocio: el metodo debe ser aprobado antes de utilizarlo.
CREATE FUNCTION sgi_finanzas_privado.fn_prepago_devengo_prorrata_v1(
    p_capital numeric, p_numerador numeric, p_denominador numeric,
    p_inicio date, p_fin date, p_corte date
) RETURNS numeric
LANGUAGE plpgsql IMMUTABLE SECURITY INVOKER
SET search_path = pg_catalog
AS $$
BEGIN
    IF p_capital IS NULL OR p_numerador IS NULL OR p_denominador IS NULL
        OR p_inicio IS NULL OR p_fin IS NULL OR p_corte IS NULL
        OR p_capital < 0 OR p_capital <> round(p_capital,2)
        OR p_numerador < 0 OR p_denominador <= 0 OR p_fin <= p_inicio
        OR p_corte < p_inicio OR p_corte > p_fin
        OR NOT isfinite(p_inicio) OR NOT isfinite(p_fin) OR NOT isfinite(p_corte)
        OR p_capital::text IN ('NaN','Infinity','-Infinity')
        OR p_numerador::text IN ('NaN','Infinity','-Infinity')
        OR p_denominador::text IN ('NaN','Infinity','-Infinity') THEN
        RAISE EXCEPTION 'DEVENGO_INVALIDO|Datos fuera del periodo o tasa invalida.';
    END IF;
    RETURN round(p_capital * p_numerador * (p_corte-p_inicio)
        / (p_denominador * (p_fin-p_inicio)),2);
END;
$$;
REVOKE ALL ON FUNCTION sgi_finanzas_privado.fn_prepago_devengo_prorrata_v1(numeric,numeric,numeric,date,date,date)
FROM PUBLIC, anon, authenticated, service_role, sigi_app_user, sgi_backend_user;
