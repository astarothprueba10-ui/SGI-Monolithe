BEGIN;
-- Las modalidades laborales permanecen en condiciones_laborales. Solo tasas comerciales independientes, versionadas.
CREATE TABLE sgi_asesores_privado.tasas_comision_asesor (
 id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
 id_asesor bigint NOT NULL REFERENCES public.com_asesores(id_asesor),
 id_trabajador bigint NOT NULL REFERENCES public.rrhh_trabajadores(id_trabajador),
 desde date NOT NULL,
 usar_general boolean NOT NULL,
 tasa_contado numeric(7,4), tasa_financiada numeric(7,4),
 motivo text NOT NULL CHECK(length(trim(motivo)) BETWEEN 5 AND 500),
 generado_por bigint NOT NULL REFERENCES public.seg_usuarios(id_usuario),
 creado_en timestamptz NOT NULL DEFAULT now(),
 UNIQUE(id_asesor,id_trabajador,desde),
 CHECK((usar_general AND tasa_contado IS NULL AND tasa_financiada IS NULL) OR
 (NOT usar_general AND tasa_contado IS NOT NULL AND tasa_financiada IS NOT NULL AND tasa_contado BETWEEN 0 AND 100 AND tasa_financiada BETWEEN 0 AND 100))
);
ALTER TABLE sgi_asesores_privado.tasas_comision_asesor ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE sgi_asesores_privado.tasas_comision_asesor FROM PUBLIC,anon,authenticated,service_role,sigi_app_user,sgi_backend_user;

CREATE OR REPLACE FUNCTION public.sp_asesores_tasa_personalizada_v1(p_actor bigint,p_asesor bigint,p_desde date,p_general boolean,p_contado numeric,p_financiada numeric,p_motivo text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'pg_catalog','public','pg_temp' AS $$
DECLARE w bigint; c sgi_asesores_privado.condiciones_laborales%ROWTYPE; nuevo bigint; hoy date:=rrhh_contratos_privado.hoy();
BEGIN
 PERFORM sgi_asesores_privado.exigir(p_actor,'advisors.commercial_configure',p_asesor);
 IF p_asesor IS NULL OR p_general IS NULL OR p_desde IS NULL OR p_desde<=hoy OR p_motivo IS NULL OR length(trim(p_motivo)) NOT BETWEEN 5 AND 500 THEN RAISE EXCEPTION 'ASESOR_INVALIDO|Vigencia posterior a hoy y sustento requeridos.'; END IF;
 IF (p_general AND (p_contado IS NOT NULL OR p_financiada IS NOT NULL)) OR (NOT p_general AND (p_contado IS NULL OR p_financiada IS NULL OR p_contado NOT BETWEEN 0 AND 100 OR p_financiada NOT BETWEEN 0 AND 100 OR scale(p_contado)>4 OR scale(p_financiada)>4)) THEN RAISE EXCEPTION 'ASESOR_INVALIDO|Tasas inválidas.'; END IF;
 PERFORM 1 FROM public.com_asesores a JOIN public.cfg_tipos_asesor t USING(id_tipo_asesor) WHERE a.id_asesor=p_asesor AND t.codigo='INTERNO' AND EXISTS(SELECT 1 FROM public.sp_listar_asesores() o WHERE o.id_asesor=a.id_asesor) FOR UPDATE OF a;
 IF NOT FOUND THEN RAISE EXCEPTION 'ASESOR_CONFLICTO|Asesor interno activo requerido.'; END IF;
 IF EXISTS(SELECT 1 FROM public.com_asesores a JOIN public.seg_usuarios u USING(id_persona) WHERE a.id_asesor=p_asesor AND u.id_usuario=p_actor) THEN RAISE EXCEPTION 'ASESOR_DENEGADO|No puede modificar sus propias condiciones.'; END IF;
 SELECT t.id_trabajador INTO STRICT w FROM public.rrhh_trabajadores t JOIN public.com_asesores a USING(id_persona) JOIN public.cfg_estados_trabajador e USING(id_estado_trabajador)
 WHERE a.id_asesor=p_asesor AND e.codigo='ACTIVO' AND e.activo AND t.fecha_ingreso<=p_desde AND (t.fecha_cese IS NULL OR t.fecha_cese>=p_desde) FOR UPDATE OF t;
 IF NOT rrhh_contratos_privado.vigente(w,p_desde) THEN RAISE EXCEPTION 'ASESOR_CONFLICTO|Contrato no vigente para la fecha elegida.'; END IF;
 SELECT * INTO c FROM sgi_asesores_privado.condiciones_laborales WHERE id_trabajador=w AND desde<=p_desde ORDER BY desde DESC LIMIT 1;
 IF c.id_condicion IS NULL OR c.esquema NOT IN ('SOLO_COMISION','GENERAL','PERSONALIZADA') THEN RAISE EXCEPTION 'ASESOR_CONFLICTO|La modalidad económica no admite comisiones.'; END IF;
 IF EXISTS(SELECT 1 FROM sgi_asesores_privado.tasas_comision_asesor WHERE id_asesor=p_asesor AND id_trabajador=w AND desde>=p_desde) THEN RAISE EXCEPTION 'ASESOR_CONFLICTO|La versión debe ser posterior a las existentes.'; END IF;
 INSERT INTO sgi_asesores_privado.tasas_comision_asesor(id_asesor,id_trabajador,desde,usar_general,tasa_contado,tasa_financiada,motivo,generado_por) VALUES(p_asesor,w,p_desde,p_general,p_contado,p_financiada,trim(p_motivo),p_actor) RETURNING id INTO nuevo;
 RETURN jsonb_build_object('id',nuevo,'idTrabajador',w);
EXCEPTION WHEN NO_DATA_FOUND OR TOO_MANY_ROWS THEN RAISE EXCEPTION 'ASESOR_CONFLICTO|Se requiere expediente laboral activo único.';
END $$;

-- Mantiene el contrato JSON anterior y corrige el enlace laboral mediante el trabajador, incluso sin horario.
CREATE OR REPLACE FUNCTION public.sp_asesores_fundamentos_listar_v2(p_actor bigint)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'pg_catalog','public','pg_temp' AS $$
DECLARE base jsonb; asesores jsonb;
BEGIN
 base:=public.sp_asesores_fundamentos_listar_v1(p_actor);
 SELECT coalesce(jsonb_agg(a||jsonb_build_object(
 'laborales',CASE WHEN a->>'idTrabajador' IS NULL THEN a->'laborales' ELSE coalesce((SELECT jsonb_agg(to_jsonb(l) ORDER BY l.desde DESC) FROM (
 SELECT c.id_condicion id,c.desde,c.sueldo_mensual sueldo,c.id_moneda "idMoneda",c.id_horario "idHorario",c.id_tipo_vinculo "idVinculo",h.nombre horario,trim(m.codigo) moneda,c.motivo,c.generado_por actor,sgi_asesores_privado.nombre_actor(c.generado_por) "actorNombre",c.esquema,c.tasa_contado "tasaContado",c.tasa_financiada "tasaFinanciada",c.creado_en "creadoEn",lead(c.desde) OVER(ORDER BY c.desde)-1 hasta
 FROM sgi_asesores_privado.condiciones_laborales c LEFT JOIN public.rrhh_horarios h USING(id_horario) JOIN public.cfg_monedas m USING(id_moneda) WHERE c.id_trabajador=(a->>'idTrabajador')::bigint) l),'[]'::jsonb) END,
 'personalizadas',coalesce((SELECT jsonb_agg(to_jsonb(v) ORDER BY v.desde DESC) FROM (
 SELECT t.id,t.desde,t.usar_general "usarGeneral",t.tasa_contado "tasaContado",t.tasa_financiada "tasaFinanciada",t.motivo,t.generado_por actor,sgi_asesores_privado.nombre_actor(t.generado_por) "actorNombre",t.creado_en "creadoEn",lead(t.desde) OVER(ORDER BY t.desde)-1 hasta
 FROM sgi_asesores_privado.tasas_comision_asesor t WHERE t.id_asesor=(a->>'id')::bigint AND t.id_trabajador=(a->>'idTrabajador')::bigint) v),'[]'::jsonb)
 ) ORDER BY a->>'nombre'),'[]'::jsonb) INTO asesores FROM jsonb_array_elements(base->'asesores') a;
 RETURN base||jsonb_build_object('asesores',asesores,'motorHabilitado',coalesce((SELECT habilitado FROM sgi_asesores_privado.motor WHERE unico),false));
END $$;

CREATE OR REPLACE FUNCTION sgi_asesores_privado.previsualizar(p_venta bigint, p_historico boolean)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
DECLARE resultado jsonb; politica sgi_asesores_privado.politicas%ROWTYPE; laboral sgi_asesores_privado.condiciones_laborales%ROWTYPE; externa sgi_asesores_privado.condiciones_externas%ROWTYPE; fila record; personalizada sgi_asesores_privado.tasas_comision_asesor%ROWTYPE;
 referencia date; total_part numeric; cantidad integer; principales integer; tasa numeric; valor numeric; items jsonb:='[]'::jsonb; origen_regla text;
BEGIN
 resultado:=sgi_asesores_privado.elegibilidad(p_venta);
 IF NOT coalesce((resultado->>'elegible')::boolean,false) THEN RETURN resultado; END IF;
 referencia:=CASE WHEN p_historico THEN (now() AT TIME ZONE 'America/Lima')::date ELSE (resultado->>'fechaFirma')::date END;
 resultado:=resultado||jsonb_build_object('fechaReferenciaPolitica',referencia,'politicaReferencia',CASE WHEN p_historico THEN 'REGULARIZACION_ACTUAL' ELSE 'FECHA_FIRMA' END);
 SELECT count(*),coalesce(sum(porcentaje_participacion),0),count(*) FILTER(WHERE es_principal) INTO cantidad,total_part,principales FROM public.com_ventas_asesores WHERE id_venta=p_venta;
 IF cantidad=0 OR total_part<>100 OR principales<>1 OR EXISTS(SELECT 1 FROM public.com_ventas_asesores WHERE id_venta=p_venta AND (porcentaje_participacion IS NULL OR porcentaje_participacion<=0)) THEN RETURN resultado||jsonb_build_object('elegible',false,'motivo','ATRIBUCION_COMERCIAL_INCOMPLETA'); END IF;
 FOR fila IN SELECT va.id_venta_asesor,va.id_asesor,va.porcentaje_participacion,a.id_tipo_asesor,t.codigo tipo,a.fecha_inicio,a.fecha_fin,ea.permite_operar,
 concat_ws(' ',p.nombres,p.apellido_paterno,p.apellido_materno) nombre FROM public.com_ventas_asesores va
 JOIN public.com_asesores a USING(id_asesor) JOIN public.cfg_tipos_asesor t USING(id_tipo_asesor) JOIN public.cfg_estados_asesor ea USING(id_estado_asesor) JOIN public.core_personas p USING(id_persona)
 WHERE va.id_venta=p_venta ORDER BY va.id_venta_asesor
 LOOP
   tasa:=NULL;origen_regla:=NULL;personalizada:=NULL;
   IF fila.tipo='INTERNO' THEN
     SELECT c.* INTO laboral FROM sgi_asesores_privado.condiciones_laborales c
 JOIN public.rrhh_trabajadores w USING(id_trabajador) JOIN public.com_asesores a USING(id_persona)
 WHERE a.id_asesor=fila.id_asesor AND c.desde<=referencia
 AND w.fecha_ingreso<=referencia AND (w.fecha_cese IS NULL OR w.fecha_cese>=referencia)
 AND rrhh_contratos_privado.vigente(w.id_trabajador,referencia)
 ORDER BY c.desde DESC,c.id_condicion DESC LIMIT 1;
     IF laboral.id_condicion IS NULL THEN RETURN resultado||jsonb_build_object('elegible',false,'motivo','CONDICION_LABORAL_NO_CONFIGURADA','asesor',fila.nombre); END IF;
     SELECT * INTO personalizada FROM sgi_asesores_privado.tasas_comision_asesor WHERE id_asesor=fila.id_asesor AND id_trabajador=laboral.id_trabajador AND desde<=referencia ORDER BY desde DESC LIMIT 1;
     IF laboral.esquema IN ('SUELDO_FIJO','HONORARIOS_FIJOS') THEN tasa:=0; origen_regla:='SUELDO_FIJO';
     ELSIF personalizada.id IS NOT NULL AND NOT personalizada.usar_general THEN
       tasa:=CASE WHEN resultado->>'modalidad'='CONTADO' THEN personalizada.tasa_contado ELSE personalizada.tasa_financiada END; origen_regla:='ASESOR_PERSONALIZADA';
     ELSIF laboral.esquema='PERSONALIZADA' AND personalizada.id IS NULL THEN
       tasa:=CASE WHEN resultado->>'modalidad'='CONTADO' THEN laboral.tasa_contado ELSE laboral.tasa_financiada END; origen_regla:='LABORAL_PERSONALIZADA';
     ELSE
       SELECT * INTO politica FROM sgi_asesores_privado.politicas WHERE desde IS NOT NULL AND desde<=referencia ORDER BY desde DESC LIMIT 1;
       IF politica.id_politica IS NULL THEN RETURN resultado||jsonb_build_object('elegible',false,'motivo','POLITICA_SIN_VIGENCIA'); END IF;
       tasa:=CASE WHEN resultado->>'modalidad'='CONTADO' THEN politica.tasa_contado ELSE politica.tasa_financiada END; origen_regla:='POLITICA_GENERAL';
     END IF;
   ELSIF fila.tipo='EXTERNO' AND fila.permite_operar AND EXISTS(SELECT 1 FROM sgi_asesores_privado.altas_externas WHERE id_asesor=fila.id_asesor) THEN
     SELECT * INTO externa FROM sgi_asesores_privado.condiciones_externas WHERE id_asesor=fila.id_asesor AND desde<=referencia ORDER BY desde DESC LIMIT 1;
     tasa:=CASE WHEN resultado->>'modalidad'='CONTADO' THEN externa.tasa_contado ELSE externa.tasa_financiada END; origen_regla:='TASA_EXTERNA';
   END IF;
   IF tasa IS NULL THEN RETURN resultado||jsonb_build_object('elegible',false,'motivo','ASESOR_O_TASA_NO_HABILITADA','asesor',fila.nombre); END IF;
   valor:=round((resultado->>'precio')::numeric*tasa*fila.porcentaje_participacion/10000,2);
   items:=items||jsonb_build_array(jsonb_build_object('idVentaAsesor',fila.id_venta_asesor,'idAsesor',fila.id_asesor,'asesor',fila.nombre,'idTipoAsesor',fila.id_tipo_asesor,'tipo',fila.tipo,
     'participacion',fila.porcentaje_participacion,'tasa',tasa,'monto',valor,'origenRegla',origen_regla,
     'idPolitica',CASE WHEN origen_regla='POLITICA_GENERAL' THEN politica.id_politica END,
     'idCondicionLaboral',CASE WHEN fila.tipo='INTERNO' THEN laboral.id_condicion END,
     'idCondicionExterna',CASE WHEN fila.tipo='EXTERNO' THEN externa.id_condicion END)||CASE WHEN fila.tipo='INTERNO' AND personalizada.id IS NOT NULL AND origen_regla IN ('ASESOR_PERSONALIZADA','POLITICA_GENERAL') THEN jsonb_build_object('idTasaPersonalizada',personalizada.id) ELSE '{}'::jsonb END);
 END LOOP;
 RETURN resultado||jsonb_build_object('items',items,'totalComision',(SELECT coalesce(sum((i->>'monto')::numeric),0) FROM jsonb_array_elements(items) i));
END $function$;
REVOKE ALL ON FUNCTION public.sp_asesores_tasa_personalizada_v1(bigint,bigint,date,boolean,numeric,numeric,text), public.sp_asesores_fundamentos_listar_v2(bigint) FROM PUBLIC,anon,authenticated;
REVOKE ALL ON FUNCTION public.sp_asesores_tasa_personalizada_v1(bigint,bigint,date,boolean,numeric,numeric,text) FROM service_role;
GRANT EXECUTE ON FUNCTION public.sp_asesores_tasa_personalizada_v1(bigint,bigint,date,boolean,numeric,numeric,text) TO sigi_app_user,sgi_backend_user;
COMMIT;
