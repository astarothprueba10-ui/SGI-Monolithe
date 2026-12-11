-- Se ejecuta exclusivamente en el runner desechable RRHH.
DO $$
DECLARE p date:=(date_trunc('month',rrhh_contratos_privado.hoy())-interval '1 month')::date;
 l bigint; otra bigint; h text:=repeat('a',64); r jsonb;
BEGIN
 INSERT INTO sgi_asesores_privado.liquidaciones(id_asesor,periodo,hasta,id_moneda,estado,snapshot,total,huella,revisado_por,motivo)
 VALUES(31,p,p+14,1,'REVISADA','{}',100,h,1,'Fixture comercial de anulación') RETURNING id_liquidacion INTO l;
 INSERT INTO sgi_asesores_privado.liquidaciones(id_asesor,periodo,hasta,id_moneda,estado,snapshot,total,huella,revisado_por,motivo)
 VALUES(31,p+15,sgi_asesores_privado.fin_quincena(p+15),1,'REVISADA','{}',200,h,1,'Fixture comercial independiente') RETURNING id_liquidacion INTO otra;
 INSERT INTO sgi_asesores_privado.liquidacion_conceptos(id_liquidacion,tipo,origen,importe,detalle)
 VALUES(l,'COMISION',340001,100,'{}'),(otra,'COMISION',340002,200,'{}');
 BEGIN
  PERFORM public.sp_asesores_liquidacion_decidir_v1(1,l,'ANULAR',repeat('b',64),'Huella incorrecta en caso sintético');
  RAISE EXCEPTION 'FAIL: aceptó huella incorrecta';
 EXCEPTION WHEN raise_exception THEN IF SQLERRM NOT LIKE 'ASESOR_INVALIDO%' THEN RAISE; END IF; END;
 r:=public.sp_asesores_liquidacion_decidir_v1(1,l,'ANULAR',h,'Anulación comercial sintética autorizada');
 IF r->>'estado' IS DISTINCT FROM 'ANULADA' OR (SELECT estado FROM sgi_asesores_privado.liquidaciones WHERE id_liquidacion=l) IS DISTINCT FROM 'ANULADA' THEN RAISE EXCEPTION 'FAIL: anulación comercial'; END IF;
 IF EXISTS(SELECT 1 FROM sgi_asesores_privado.liquidacion_conceptos WHERE id_liquidacion=l AND activo) OR NOT EXISTS(SELECT 1 FROM sgi_asesores_privado.liquidacion_conceptos WHERE id_liquidacion=otra AND activo) THEN RAISE EXCEPTION 'FAIL: liberación selectiva'; END IF;
 IF (SELECT estado FROM sgi_asesores_privado.liquidaciones WHERE id_liquidacion=otra) IS DISTINCT FROM 'REVISADA' THEN RAISE EXCEPTION 'FAIL: afectó liquidación ajena'; END IF;
 IF NOT EXISTS(SELECT 1 FROM sgi_asesores_privado.liquidacion_eventos WHERE id_liquidacion=l AND evento='ANULADA' AND actor=1) THEN RAISE EXCEPTION 'FAIL: falta auditoría'; END IF;
 RAISE NOTICE 'RRHH 340: anulación comercial, huella, liberación selectiva y auditoría';
END $$;
