-- 332: bonos y liquidación interna por trabajador no comercial. Finanzas se habilita en un bloque posterior.
BEGIN;
ALTER TABLE sgi_asesores_privado.bonos ALTER COLUMN id_asesor DROP NOT NULL,
 ADD COLUMN id_trabajador bigint REFERENCES public.rrhh_trabajadores(id_trabajador),
 ADD CONSTRAINT bono_identidad_rrhh CHECK ((id_asesor IS NOT NULL AND id_trabajador IS NULL) OR (id_asesor IS NULL AND id_trabajador IS NOT NULL AND tipo IN ('FIJO','EXTRAORDINARIO')));
CREATE UNIQUE INDEX bono_trabajador_nombre_activo ON sgi_asesores_privado.bonos(id_trabajador,periodo,lower(trim(nombre))) WHERE id_trabajador IS NOT NULL AND anulado_en IS NULL;
ALTER TABLE sgi_asesores_privado.liquidaciones ALTER COLUMN id_asesor DROP NOT NULL,
 ADD COLUMN id_trabajador bigint REFERENCES public.rrhh_trabajadores(id_trabajador),
 ADD CONSTRAINT liquidacion_identidad_rrhh CHECK ((id_asesor IS NOT NULL AND id_trabajador IS NULL) OR (id_asesor IS NULL AND id_trabajador IS NOT NULL)),
 ADD CONSTRAINT liquidacion_rrhh_sin_desembolso CHECK (id_trabajador IS NULL OR estado IN ('REVISADA','OBSERVADA','ANULADA'));
CREATE UNIQUE INDEX liquidacion_trabajador_periodo_activa ON sgi_asesores_privado.liquidaciones(id_trabajador,periodo) WHERE id_trabajador IS NOT NULL AND estado<>'ANULADA';

CREATE FUNCTION sgi_asesores_privado.trabajador_liquidacion_general(p_trabajador bigint) RETURNS boolean
 LANGUAGE sql STABLE SET search_path=pg_catalog,pg_temp AS $$
 SELECT EXISTS(SELECT 1 FROM public.rrhh_trabajadores w WHERE w.id_trabajador=p_trabajador AND NOT EXISTS(SELECT 1 FROM public.com_asesores a WHERE a.id_persona=w.id_persona))
 $$;
CREATE FUNCTION sgi_asesores_privado.preliquidar_trabajador(p_trabajador bigint,p_periodo date,p_excluir bigint DEFAULT NULL) RETURNS jsonb
 LANGUAGE plpgsql STABLE SET search_path=pg_catalog,pg_temp AS $$
DECLARE fin date; dias integer; faltan integer; sin_jornada integer; pendientes integer; revision jsonb; nrev integer;
 items jsonb:='[]'; alertas jsonb:='[]'; monedas integer[]; sueldo numeric; bonos numeric; descuentos numeric; neto numeric; datos jsonb;
BEGIN
 PERFORM sgi_asesores_privado.periodo_valido(p_periodo);
 IF NOT isfinite(p_periodo) OR NOT sgi_asesores_privado.trabajador_liquidacion_general(p_trabajador) THEN RAISE EXCEPTION 'ASESOR_INVALIDO|Utilice la liquidación comercial del asesor o seleccione un trabajador válido.'; END IF;
 fin:=sgi_asesores_privado.fin_quincena(p_periodo); dias:=fin-p_periodo+1;
 WITH laborales AS (
 SELECT g::date d,c.id_condicion,c.sueldo_mensual,c.id_moneda,c.esquema,c.id_horario,
  EXISTS(SELECT 1 FROM sgi_asesores_privado.jornadas j WHERE j.id_condicion=c.id_condicion AND j.id_trabajador=p_trabajador AND j.desde<=g::date) jornada
 FROM public.rrhh_trabajadores w CROSS JOIN generate_series(p_periodo::timestamp,fin::timestamp,interval '1 day') g
 LEFT JOIN LATERAL(SELECT l.* FROM sgi_asesores_privado.condiciones_laborales l WHERE l.id_trabajador=w.id_trabajador AND l.desde<=g::date ORDER BY l.desde DESC,l.id_condicion DESC LIMIT 1)c ON true
 WHERE w.id_trabajador=p_trabajador AND w.fecha_ingreso<=g::date AND (w.fecha_cese IS NULL OR w.fecha_cese>=g::date) AND rrhh_contratos_privado.vigente(w.id_trabajador,g::date)
 )
 SELECT count(*) FILTER(WHERE id_condicion IS NULL),count(*) FILTER(WHERE id_horario IS NOT NULL AND NOT jornada),
 coalesce((SELECT jsonb_agg(jsonb_build_object('tipo','SUELDO','origen',x.id_condicion,'idMoneda',x.id_moneda,'importe',x.importe,'detalle',to_jsonb(x)) ORDER BY x.id_condicion)
 FROM (SELECT id_condicion,id_moneda,sueldo_mensual,esquema,min(d) desde,max(d) hasta,count(*) dias,round(sueldo_mensual*count(*)/(2*dias),2) importe
 FROM laborales WHERE id_condicion IS NOT NULL AND sueldo_mensual>0 GROUP BY id_condicion,id_moneda,sueldo_mensual,esquema)x),'[]')
 INTO faltan,sin_jornada,items FROM laborales;
 IF faltan>0 THEN alertas:=alertas||jsonb_build_array('FALTAN_CONDICIONES_LABORALES:'||faltan); END IF;
 IF sin_jornada>0 THEN alertas:=alertas||jsonb_build_array('SIN_JORNADA:'||sin_jornada); END IF;
 SELECT count(*) INTO pendientes FROM sgi_asesores_privado.asistencias WHERE id_trabajador=p_trabajador AND fecha BETWEEN p_periodo AND fin AND estado='FALTA_PENDIENTE';
 IF pendientes>0 THEN alertas:=alertas||jsonb_build_array('FALTAS_POR_EVALUAR:'||pendientes); END IF;
 SELECT coalesce(jsonb_agg(jsonb_build_object('fecha',g::date,'id',r->'id','version',r->'version','estado',r->'estado','decision',r->'decision','datos',r->'datos') ORDER BY g),'[]'),count(*) FILTER(WHERE r->>'estado'<>'RESUELTA')
 INTO revision,nrev FROM generate_series(p_periodo::timestamp,fin::timestamp,interval '1 day') g CROSS JOIN LATERAL (SELECT sgi_asesores_privado.incidencia_estado_rrhh(p_trabajador,g::date) r) q WHERE r IS NOT NULL;
 IF nrev>0 THEN alertas:=alertas||jsonb_build_array('INCIDENCIAS_LABORALES_POR_EVALUAR:'||nrev); END IF;
 items:=items||coalesce((SELECT jsonb_agg(jsonb_build_object('tipo','BONO','origen',b.id_bono,'idMoneda',b.id_moneda,'importe',b.monto,'detalle',jsonb_build_object('nombre',b.nombre,'tipo',b.tipo)) ORDER BY b.id_bono)
 FROM sgi_asesores_privado.bonos b WHERE b.id_trabajador=p_trabajador AND b.periodo=p_periodo AND b.anulado_en IS NULL AND NOT EXISTS(SELECT 1 FROM sgi_asesores_privado.liquidacion_conceptos x WHERE x.tipo='BONO' AND x.origen=b.id_bono AND x.activo AND x.id_liquidacion IS DISTINCT FROM p_excluir)),'[]');
 items:=items||coalesce((SELECT jsonb_agg(jsonb_build_object('tipo','DESCUENTO','origen',a.id_asistencia,'idMoneda',a.id_moneda,'importe',-a.descuento_propuesto,'detalle',jsonb_build_object('fecha',a.fecha,'version',a.version,'sueldo',a.sueldo_base,'divisor',a.divisor_dias)) ORDER BY a.id_asistencia)
 FROM sgi_asesores_privado.asistencias a WHERE a.id_trabajador=p_trabajador AND a.fecha BETWEEN p_periodo AND fin AND a.estado='INJUSTIFICADA' AND NOT EXISTS(SELECT 1 FROM sgi_asesores_privado.liquidacion_conceptos x WHERE x.tipo='DESCUENTO' AND x.origen=a.id_asistencia AND x.activo AND x.id_liquidacion IS DISTINCT FROM p_excluir)),'[]');
 SELECT array_agg(DISTINCT (x->>'idMoneda')::integer),coalesce(sum((x->>'importe')::numeric) FILTER(WHERE x->>'tipo'='SUELDO'),0),coalesce(sum((x->>'importe')::numeric) FILTER(WHERE x->>'tipo'='BONO'),0),-coalesce(sum((x->>'importe')::numeric) FILTER(WHERE x->>'tipo'='DESCUENTO'),0),coalesce(sum((x->>'importe')::numeric),0)
 INTO monedas,sueldo,bonos,descuentos,neto FROM jsonb_array_elements(items)x;
 IF coalesce(cardinality(monedas),0)<>1 THEN alertas:=alertas||jsonb_build_array(CASE WHEN monedas IS NULL THEN 'SIN_CONCEPTOS' ELSE 'MONEDAS_DISTINTAS' END); END IF;
 IF neto<0 OR descuentos>sueldo THEN alertas:=alertas||jsonb_build_array('DESCUENTO_SUPERA_SUELDO'); END IF;
 IF fin>=rrhh_contratos_privado.hoy() THEN alertas:=alertas||jsonb_build_array('QUINCENA_NO_CERRADA'); END IF;
 datos:=jsonb_build_object('idTrabajador',p_trabajador,'periodo',p_periodo,'hasta',fin,'idMoneda',CASE WHEN cardinality(monedas)=1 THEN monedas[1] END,'items',items,'sueldo',sueldo,'comisiones',0,'bonos',bonos,'descuentos',descuentos,'total',neto,'incidencias',alertas,'revisionLaboral',revision,'criterio','MITAD_MENSUAL_PRORRATEADA_POR_DIAS_CALENDARIO');
 RETURN datos||jsonb_build_object('huella',encode(sha256(convert_to(datos::text,'UTF8')),'hex'),'listo',jsonb_array_length(alertas)=0);
END $$;

CREATE FUNCTION public.sp_rrhh_preliquidar_v1(p_actor bigint,p_trabajador bigint,p_periodo date) RETURNS jsonb
 LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog,pg_temp AS $$
BEGIN PERFORM sgi_asesores_privado.exigir_trabajador(p_actor,p_trabajador); RETURN sgi_asesores_privado.preliquidar_trabajador(p_trabajador,p_periodo); END $$;

CREATE FUNCTION public.sp_rrhh_bono_v1(p_actor bigint,p_trabajador bigint,p_periodo date,p_tipo text,p_nombre text,p_moneda integer,p_monto numeric,p_motivo text) RETURNS jsonb
 LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,pg_temp AS $$
DECLARE b bigint;
BEGIN
 PERFORM sgi_asesores_privado.exigir_trabajador(p_actor,p_trabajador);
 PERFORM sgi_asesores_privado.exigir(p_actor,'advisors.commercial_configure');
 PERFORM sgi_asesores_privado.periodo_valido(p_periodo);
 PERFORM 1 FROM public.rrhh_trabajadores WHERE id_trabajador=p_trabajador FOR UPDATE;
 IF NOT sgi_asesores_privado.trabajador_liquidacion_general(p_trabajador) OR NOT EXISTS(SELECT 1 FROM generate_series(p_periodo::timestamp,sgi_asesores_privado.fin_quincena(p_periodo)::timestamp,interval '1 day') g WHERE rrhh_contratos_privado.vigente(p_trabajador,g::date) AND EXISTS(SELECT 1 FROM sgi_asesores_privado.condiciones_laborales c WHERE c.id_trabajador=p_trabajador AND c.desde<=g::date AND c.id_moneda=p_moneda))
 THEN RAISE EXCEPTION 'ASESOR_CONFLICTO|Sin condición económica y contrato aplicables.'; END IF;
 IF p_tipo IS NULL OR p_tipo NOT IN ('FIJO','EXTRAORDINARIO') OR length(trim(coalesce(p_nombre,''))) NOT BETWEEN 3 AND 120 OR length(trim(coalesce(p_motivo,''))) NOT BETWEEN 10 AND 500 OR p_monto IS NULL OR p_monto<=0 OR p_monto>=1e12 OR scale(p_monto)>2 OR NOT EXISTS(SELECT 1 FROM public.cfg_monedas WHERE id_moneda=p_moneda AND activo AND trim(codigo)='PEN') THEN RAISE EXCEPTION 'ASESOR_INVALIDO|Bono, moneda o motivo inválidos.'; END IF;
 IF EXISTS(SELECT 1 FROM sgi_asesores_privado.liquidaciones WHERE id_trabajador=p_trabajador AND periodo=p_periodo AND estado<>'ANULADA') THEN RAISE EXCEPTION 'ASESOR_CONFLICTO|Quincena reservada.'; END IF;
 INSERT INTO sgi_asesores_privado.bonos(id_trabajador,periodo,tipo,nombre,id_moneda,monto,motivo,actor) VALUES(p_trabajador,p_periodo,p_tipo,trim(p_nombre),p_moneda,p_monto,trim(p_motivo),p_actor) RETURNING id_bono INTO b;
 RETURN jsonb_build_object('id',b);
EXCEPTION WHEN unique_violation THEN RAISE EXCEPTION 'ASESOR_CONFLICTO|Bono repetido.';
END $$;

CREATE FUNCTION public.sp_rrhh_bono_anular_v1(p_actor bigint,p_id bigint,p_motivo text) RETURNS jsonb
 LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,pg_temp AS $$
DECLARE b sgi_asesores_privado.bonos%ROWTYPE;
BEGIN
 SELECT * INTO b FROM sgi_asesores_privado.bonos WHERE id_bono=p_id AND id_trabajador IS NOT NULL;
 IF NOT FOUND THEN RAISE EXCEPTION 'ASESOR_INVALIDO|Bono general inexistente.'; END IF;
 PERFORM sgi_asesores_privado.exigir_trabajador(p_actor,b.id_trabajador); PERFORM sgi_asesores_privado.exigir(p_actor,'advisors.commercial_configure');
 PERFORM 1 FROM public.rrhh_trabajadores WHERE id_trabajador=b.id_trabajador FOR UPDATE;
 SELECT * INTO b FROM sgi_asesores_privado.bonos WHERE id_bono=p_id FOR UPDATE;
 IF b.anulado_en IS NOT NULL OR EXISTS(SELECT 1 FROM sgi_asesores_privado.liquidaciones WHERE id_trabajador=b.id_trabajador AND periodo=b.periodo AND estado<>'ANULADA') THEN RAISE EXCEPTION 'ASESOR_CONFLICTO|Bono anulado o quincena reservada.'; END IF;
 IF length(trim(coalesce(p_motivo,''))) NOT BETWEEN 20 AND 500 THEN RAISE EXCEPTION 'ASESOR_INVALIDO|Sustento obligatorio.'; END IF;
 UPDATE sgi_asesores_privado.bonos SET anulado_en=now(),anulado_por=p_actor,motivo_anulacion=trim(p_motivo) WHERE id_bono=p_id;
 RETURN jsonb_build_object('id',p_id,'estado','ANULADO');
END $$;

CREATE FUNCTION public.sp_rrhh_liquidacion_revisar_v1(p_actor bigint,p_trabajador bigint,p_periodo date,p_huella text,p_motivo text) RETURNS jsonb
 LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,pg_temp AS $$
DECLARE datos jsonb; l bigint; x jsonb;
BEGIN
 PERFORM sgi_asesores_privado.exigir_trabajador(p_actor,p_trabajador);
 PERFORM 1 FROM public.rrhh_trabajadores WHERE id_trabajador=p_trabajador FOR UPDATE;
 IF length(trim(coalesce(p_motivo,''))) NOT BETWEEN 20 AND 500 THEN RAISE EXCEPTION 'ASESOR_INVALIDO|Sustento obligatorio.'; END IF;
 IF EXISTS(SELECT 1 FROM sgi_asesores_privado.liquidaciones WHERE id_trabajador=p_trabajador AND periodo=p_periodo AND estado<>'ANULADA') THEN RAISE EXCEPTION 'ASESOR_CONFLICTO|Liquidación activa.'; END IF;
 datos:=sgi_asesores_privado.preliquidar_trabajador(p_trabajador,p_periodo);
 IF NOT (datos->>'listo')::boolean OR p_huella IS DISTINCT FROM datos->>'huella' THEN RAISE EXCEPTION 'ASESOR_CONFLICTO|Preliquidación cambió o tiene incidencias.'; END IF;
 INSERT INTO sgi_asesores_privado.liquidaciones(id_trabajador,periodo,hasta,id_moneda,estado,snapshot,total,huella,revisado_por,motivo)
 VALUES(p_trabajador,p_periodo,(datos->>'hasta')::date,(datos->>'idMoneda')::int,'REVISADA',datos,(datos->>'total')::numeric,p_huella,p_actor,trim(p_motivo)) RETURNING id_liquidacion INTO l;
 FOR x IN SELECT value FROM jsonb_array_elements(datos->'items') LOOP
  INSERT INTO sgi_asesores_privado.liquidacion_conceptos(id_liquidacion,tipo,origen,importe,detalle) VALUES(l,x->>'tipo',(x->>'origen')::bigint,(x->>'importe')::numeric,x->'detalle');
 END LOOP;
 INSERT INTO sgi_asesores_privado.liquidacion_eventos(id_liquidacion,evento,motivo,actor) VALUES(l,'REVISADA',trim(p_motivo),p_actor);
 RETURN jsonb_build_object('id',l,'estado','REVISADA');
END $$;

CREATE FUNCTION public.sp_rrhh_liquidacion_anular_v1(p_actor bigint,p_id bigint,p_huella text,p_motivo text) RETURNS jsonb
 LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,pg_temp AS $$
DECLARE l sgi_asesores_privado.liquidaciones%ROWTYPE;
BEGIN
 SELECT * INTO l FROM sgi_asesores_privado.liquidaciones WHERE id_liquidacion=p_id AND id_trabajador IS NOT NULL;
 IF NOT FOUND THEN RAISE EXCEPTION 'ASESOR_INVALIDO|Liquidación general inexistente.'; END IF;
 PERFORM sgi_asesores_privado.exigir_trabajador(p_actor,l.id_trabajador); PERFORM sgi_asesores_privado.exigir(p_actor,'advisors.commercial_configure');
 PERFORM 1 FROM public.rrhh_trabajadores WHERE id_trabajador=l.id_trabajador FOR UPDATE;
 SELECT * INTO l FROM sgi_asesores_privado.liquidaciones WHERE id_liquidacion=p_id FOR UPDATE;
 IF l.estado NOT IN ('REVISADA','OBSERVADA') OR l.huella IS DISTINCT FROM p_huella OR length(trim(coalesce(p_motivo,''))) NOT BETWEEN 20 AND 500 THEN RAISE EXCEPTION 'ASESOR_CONFLICTO|Liquidación o sustento inválidos.'; END IF;
 UPDATE sgi_asesores_privado.liquidaciones SET estado='ANULADA' WHERE id_liquidacion=p_id;
 UPDATE sgi_asesores_privado.liquidacion_conceptos SET activo=false WHERE id_liquidacion=p_id;
 INSERT INTO sgi_asesores_privado.liquidacion_eventos(id_liquidacion,evento,motivo,actor) VALUES(p_id,'ANULADA',trim(p_motivo),p_actor);
 RETURN jsonb_build_object('id',p_id,'estado','ANULADA');
END $$;

CREATE FUNCTION public.sp_rrhh_liquidaciones_listar_v1(p_actor bigint,p_periodo date) RETURNS jsonb
 LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog,pg_temp AS $$
BEGIN
 PERFORM sgi_asesores_privado.exigir_trabajador(p_actor,NULL); PERFORM sgi_asesores_privado.periodo_valido(p_periodo);
 RETURN jsonb_build_object('trabajadores',coalesce((SELECT jsonb_agg(jsonb_build_object('id',w.id_trabajador,'nombre',concat_ws(' ',p.nombres,p.apellido_paterno,p.apellido_materno)) ORDER BY p.nombres,w.id_trabajador) FROM public.rrhh_trabajadores w JOIN public.core_personas p USING(id_persona) WHERE sgi_asesores_privado.trabajador_liquidacion_general(w.id_trabajador) AND w.fecha_ingreso<=sgi_asesores_privado.fin_quincena(p_periodo) AND (w.fecha_cese IS NULL OR w.fecha_cese>=p_periodo)),'[]'),
 'monedas',coalesce((SELECT jsonb_agg(jsonb_build_object('id',id_moneda,'codigo',trim(codigo))) FROM public.cfg_monedas WHERE activo AND trim(codigo)='PEN'),'[]'),
 'bonos',coalesce((SELECT jsonb_agg(to_jsonb(b)||jsonb_build_object('cumple',b.anulado_en IS NULL,'avance',0,'responsable',concat_ws(' ',p.nombres,p.apellido_paterno,p.apellido_materno)) ORDER BY b.id_bono DESC) FROM sgi_asesores_privado.bonos b LEFT JOIN public.seg_usuarios u ON u.id_usuario=b.actor LEFT JOIN public.core_personas p ON p.id_persona=u.id_persona WHERE b.id_trabajador IS NOT NULL AND b.periodo=p_periodo),'[]'),
 'liquidaciones',coalesce((SELECT jsonb_agg(to_jsonb(l)||jsonb_build_object('revisadoNombre',concat_ws(' ',p.nombres,p.apellido_paterno,p.apellido_materno),'aprobadoNombre',NULL,'eventos',(SELECT coalesce(jsonb_agg(to_jsonb(e) ORDER BY e.id),'[]') FROM sgi_asesores_privado.liquidacion_eventos e WHERE e.id_liquidacion=l.id_liquidacion)) ORDER BY l.id_liquidacion DESC) FROM sgi_asesores_privado.liquidaciones l LEFT JOIN public.seg_usuarios u ON u.id_usuario=l.revisado_por LEFT JOIN public.core_personas p ON p.id_persona=u.id_persona WHERE l.id_trabajador IS NOT NULL AND l.periodo=p_periodo),'[]'));
END $$;

-- Aislar las consultas y decisiones comerciales existentes de registros generales.
DO $patch$
DECLARE d text;
BEGIN
 d:=pg_get_functiondef('public.sp_asesores_liquidaciones_listar_v1(bigint,date)'::regprocedure);
 IF strpos(d,'WHERE b.periodo=p_periodo')=0 OR strpos(d,'WHERE l.periodo=p_periodo')=0 THEN RAISE EXCEPTION 'RRHH_LIQ_LISTAR_ANCLA'; END IF;
 EXECUTE replace(replace(d,'WHERE b.periodo=p_periodo','WHERE b.id_asesor IS NOT NULL AND b.periodo=p_periodo'),'WHERE l.periodo=p_periodo','WHERE l.id_asesor IS NOT NULL AND l.periodo=p_periodo');
 d:=pg_get_functiondef('public.sp_asesores_bono_anular_v1(bigint,bigint,text)'::regprocedure);
 IF strpos(d,'WHERE id_bono=p_id;')=0 THEN RAISE EXCEPTION 'RRHH_BONO_ANCLA'; END IF;
 EXECUTE replace(d,'WHERE id_bono=p_id;','WHERE id_bono=p_id AND id_asesor IS NOT NULL;');
 d:=pg_get_functiondef('public.sp_asesores_liquidacion_decidir_v1(bigint,bigint,text,text,text)'::regprocedure);
 IF strpos(d,'WHERE id_liquidacion=p_id;')=0 THEN RAISE EXCEPTION 'RRHH_LIQ_DECIDIR_ANCLA'; END IF;
 EXECUTE replace(d,'WHERE id_liquidacion=p_id;','WHERE id_liquidacion=p_id AND id_asesor IS NOT NULL;');
END $patch$;

-- Las modificaciones de asistencia e incidencias invalidan una revisión general.
CREATE FUNCTION sgi_asesores_privado.observar_revision_general() RETURNS trigger
 LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,pg_temp AS $$
DECLARE w bigint; f date; l bigint;
BEGIN
 IF TG_OP='DELETE' THEN w:=OLD.id_trabajador; f:=OLD.fecha; ELSE w:=NEW.id_trabajador; f:=NEW.fecha; END IF;
 PERFORM 1 FROM public.rrhh_trabajadores WHERE id_trabajador=w FOR UPDATE;
 FOR l IN UPDATE sgi_asesores_privado.liquidaciones SET estado='OBSERVADA' WHERE id_trabajador=w AND f BETWEEN periodo AND hasta AND estado='REVISADA' RETURNING id_liquidacion LOOP
  INSERT INTO sgi_asesores_privado.liquidacion_eventos(id_liquidacion,evento,motivo) VALUES(l,'OBSERVADA','Cambio de asistencia o incidencia laboral');
 END LOOP;
 IF TG_OP='DELETE' THEN RETURN OLD; END IF; RETURN NEW;
END $$;
CREATE TRIGGER trg_rrhh_liq_asistencia AFTER INSERT OR UPDATE OR DELETE ON sgi_asesores_privado.asistencias FOR EACH ROW EXECUTE FUNCTION sgi_asesores_privado.observar_revision_general();
CREATE TRIGGER trg_rrhh_liq_incidencia AFTER INSERT OR UPDATE OR DELETE ON sgi_asesores_privado.incidencias_laborales FOR EACH ROW EXECUTE FUNCTION sgi_asesores_privado.observar_revision_general();
CREATE TRIGGER trg_rrhh_liq_marcacion AFTER INSERT OR UPDATE OR DELETE ON sgi_asesores_privado.marcaciones_asistencia FOR EACH ROW EXECUTE FUNCTION sgi_asesores_privado.observar_revision_general();

REVOKE ALL ON FUNCTION sgi_asesores_privado.trabajador_liquidacion_general(bigint),sgi_asesores_privado.preliquidar_trabajador(bigint,date,bigint),sgi_asesores_privado.observar_revision_general() FROM PUBLIC,anon,authenticated,sigi_app_user,sgi_backend_user,service_role;
REVOKE ALL ON FUNCTION public.sp_rrhh_preliquidar_v1(bigint,bigint,date),public.sp_rrhh_bono_v1(bigint,bigint,date,text,text,integer,numeric,text),public.sp_rrhh_bono_anular_v1(bigint,bigint,text),public.sp_rrhh_liquidacion_revisar_v1(bigint,bigint,date,text,text),public.sp_rrhh_liquidacion_anular_v1(bigint,bigint,text,text),public.sp_rrhh_liquidaciones_listar_v1(bigint,date) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.sp_rrhh_preliquidar_v1(bigint,bigint,date),public.sp_rrhh_bono_v1(bigint,bigint,date,text,text,integer,numeric,text),public.sp_rrhh_bono_anular_v1(bigint,bigint,text),public.sp_rrhh_liquidacion_revisar_v1(bigint,bigint,date,text,text),public.sp_rrhh_liquidacion_anular_v1(bigint,bigint,text,text),public.sp_rrhh_liquidaciones_listar_v1(bigint,date) TO sigi_app_user,sgi_backend_user;
COMMIT;
