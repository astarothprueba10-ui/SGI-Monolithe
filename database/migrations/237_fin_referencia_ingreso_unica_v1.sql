-- 237: unicidad bancaria en el punto comun de conciliacion de ingresos.
BEGIN;
SET LOCAL lock_timeout='5s';

CREATE TABLE sgi_finanzas_privado.fin_referencias_ingreso_v1 (
 id_movimiento bigint PRIMARY KEY REFERENCES public.fin_movimientos(id_movimiento) ON DELETE CASCADE,
 id_cuenta bigint NOT NULL REFERENCES public.fin_cuentas_financieras(id_cuenta_financiera),
 fecha_bancaria date NOT NULL CHECK(isfinite(fecha_bancaria)),
 referencia_normalizada text NOT NULL CHECK(length(referencia_normalizada)>0),
 CONSTRAINT uq_fin_referencia_ingreso_v1 UNIQUE(id_cuenta,fecha_bancaria,referencia_normalizada)
);
ALTER TABLE sgi_finanzas_privado.fin_referencias_ingreso_v1 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE sgi_finanzas_privado.fin_referencias_ingreso_v1
 FROM PUBLIC,anon,authenticated,service_role,sigi_app_user,sgi_backend_user;

-- No eliminar ceros, guiones ni espacios internos: pueden distinguir referencias reales.
CREATE FUNCTION sgi_finanzas_privado.fn_fin_normalizar_referencia_v1(p_ref text)
RETURNS text LANGUAGE sql IMMUTABLE SECURITY INVOKER SET search_path=pg_catalog AS $$
 SELECT nullif(lower(btrim(p_ref)),'')
$$;

CREATE FUNCTION sgi_finanzas_privado.fn_fin_sincronizar_referencia_v1(m public.fin_movimientos)
RETURNS void LANGUAGE plpgsql VOLATILE SECURITY INVOKER SET search_path=pg_catalog,public,pg_temp AS $$
DECLARE aplica boolean; ref text; fecha date;
BEGIN
 SELECT EXISTS(
  SELECT 1 FROM public.pag_pagos p JOIN public.cfg_metodos_pago mp USING(id_metodo_pago)
  JOIN public.fin_categorias c ON c.id_categoria=m.id_categoria
  JOIN public.cfg_tipos_movimiento_financiero t USING(id_tipo_movimiento_financiero)
  JOIN public.cfg_estados_movimiento_financiero e ON e.id_estado_movimiento_financiero=m.id_estado_movimiento_financiero
  WHERE p.id_pago=m.id_pago AND mp.codigo IN ('TRANSFERENCIA','DEPOSITO','YAPE_PLIN')
    AND t.codigo='INGRESO' AND e.codigo='CONFIRMADO') INTO aplica;
 IF NOT aplica THEN
   DELETE FROM sgi_finanzas_privado.fin_referencias_ingreso_v1 WHERE id_movimiento=m.id_movimiento;
   RETURN;
 END IF;
 ref:=sgi_finanzas_privado.fn_fin_normalizar_referencia_v1(m.numero_operacion);
 fecha:=(m.fecha_movimiento AT TIME ZONE 'America/Lima')::date;
 IF ref IS NULL OR fecha IS NULL OR NOT isfinite(fecha) OR m.id_cuenta_financiera IS NULL
 THEN RAISE EXCEPTION 'DATOS_INVALIDOS|Ingreso bancario confirmado requiere cuenta, fecha y referencia.'; END IF;
 INSERT INTO sgi_finanzas_privado.fin_referencias_ingreso_v1(id_movimiento,id_cuenta,fecha_bancaria,referencia_normalizada)
 VALUES(m.id_movimiento,m.id_cuenta_financiera,fecha,ref)
 ON CONFLICT(id_movimiento) DO UPDATE SET id_cuenta=excluded.id_cuenta,fecha_bancaria=excluded.fecha_bancaria,
 referencia_normalizada=excluded.referencia_normalizada
 WHERE (fin_referencias_ingreso_v1.id_cuenta,fin_referencias_ingreso_v1.fecha_bancaria,fin_referencias_ingreso_v1.referencia_normalizada)
 IS DISTINCT FROM (excluded.id_cuenta,excluded.fecha_bancaria,excluded.referencia_normalizada);
EXCEPTION WHEN unique_violation THEN
 RAISE EXCEPTION 'OPERACION_DUPLICADA|Ya existe un ingreso bancario confirmado con esta cuenta, fecha y referencia.';
END $$;

CREATE FUNCTION sgi_finanzas_privado.trg_fin_referencia_ingreso_v1()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,public,pg_temp AS $$
BEGIN
 PERFORM sgi_finanzas_privado.fn_fin_sincronizar_referencia_v1(NEW);
 RETURN NEW;
END $$;
-- Serializar la instalacion y el backfill con los escritores de movimientos.
LOCK TABLE public.fin_movimientos IN SHARE ROW EXCLUSIVE MODE;
DO $$
DECLARE m public.fin_movimientos%ROWTYPE;
BEGIN
 FOR m IN SELECT fm.* FROM public.fin_movimientos fm
 LOOP
  PERFORM sgi_finanzas_privado.fn_fin_sincronizar_referencia_v1(m);
 END LOOP;
END $$;
CREATE TRIGGER trg_fin_referencia_ingreso_v1
 AFTER INSERT OR UPDATE OF id_pago,id_categoria,id_estado_movimiento_financiero,id_cuenta_financiera,fecha_movimiento,numero_operacion
 ON public.fin_movimientos FOR EACH ROW EXECUTE FUNCTION sgi_finanzas_privado.trg_fin_referencia_ingreso_v1();

REVOKE ALL ON FUNCTION sgi_finanzas_privado.fn_fin_normalizar_referencia_v1(text),
 sgi_finanzas_privado.fn_fin_sincronizar_referencia_v1(public.fin_movimientos),
 sgi_finanzas_privado.trg_fin_referencia_ingreso_v1()
 FROM PUBLIC,anon,authenticated,service_role,sigi_app_user,sgi_backend_user;
COMMIT;
