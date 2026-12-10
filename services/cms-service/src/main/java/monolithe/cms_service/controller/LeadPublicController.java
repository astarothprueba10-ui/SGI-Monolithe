package monolithe.cms_service.controller;

import jakarta.validation.Valid;
import lombok.RequiredArgsConstructor;
import monolithe.cms_service.dto.LeadWebRequest;
import org.springframework.dao.DataAccessException;
import org.springframework.http.*;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.web.bind.annotation.*;
import org.springframework.web.server.ResponseStatusException;
import java.text.Normalizer;
import java.util.Map;

/** Public write-only endpoint. Never exposes CRM identities or data. */
@RestController
@RequestMapping("/api/public/leads")
@RequiredArgsConstructor
public class LeadPublicController {
    private final JdbcTemplate jdbc;
    @PostMapping(consumes=MediaType.APPLICATION_JSON_VALUE,produces=MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<Map<String,Boolean>> registrar(@Valid @RequestBody LeadWebRequest data){
        String name=Normalizer.normalize(data.nombre().trim().replaceAll(" +"," "),Normalizer.Form.NFC);
        try{
            if(data.idLote()!=null && data.idProyecto()==null)throw new ResponseStatusException(HttpStatus.BAD_REQUEST,"Selecciona un proyecto.");
            Boolean ok=data.idLote()==null?jdbc.queryForObject(
                "SELECT sgi_captacion_privada.registrar_v1(CAST(? AS uuid),CAST(? AS text),CAST(? AS text),CAST(? AS bigint),CAST(? AS boolean),CAST(? AS text),CAST(? AS text),CAST(? AS text),CAST(? AS text),CAST(? AS text))",
                Boolean.class,data.idSolicitud(),name,data.telefono(),data.idProyecto(),data.autorizaContacto(),
                data.utmOrigen(),data.utmMedio(),data.utmCampana(),data.utmContenido(),data.utmTermino()):jdbc.queryForObject(
                "SELECT sgi_captacion_privada.registrar_lote_v1(CAST(? AS uuid),CAST(? AS text),CAST(? AS text),CAST(? AS bigint),CAST(? AS boolean),CAST(? AS text),CAST(? AS text),CAST(? AS text),CAST(? AS text),CAST(? AS text),CAST(? AS bigint))",
                Boolean.class,data.idSolicitud(),name,data.telefono(),data.idProyecto(),data.autorizaContacto(),
                data.utmOrigen(),data.utmMedio(),data.utmCampana(),data.utmContenido(),data.utmTermino(),data.idLote());
            if(!Boolean.TRUE.equals(ok))throw new ResponseStatusException(HttpStatus.SERVICE_UNAVAILABLE,"No se confirmó la solicitud.");
            return ResponseEntity.status(HttpStatus.CREATED).cacheControl(CacheControl.noStore()).body(Map.of("recibido",true));
        }catch(DataAccessException ex){
            String m=ex.getMostSpecificCause().getMessage();
            if(m!=null&&m.contains("LEAD_LIMITE|"))throw new ResponseStatusException(HttpStatus.TOO_MANY_REQUESTS,"Demasiadas solicitudes.");
            if(m!=null&&m.contains("LEAD_INVALIDO|"))throw new ResponseStatusException(HttpStatus.BAD_REQUEST,"Revisa los datos enviados.");
            if(m!=null&&m.contains("LEAD_LOTE_NO_DISPONIBLE|"))return ResponseEntity.status(HttpStatus.CONFLICT).cacheControl(CacheControl.noStore()).body(Map.of("recibido",false,"loteNoDisponible",true));
            if(m!=null&&m.contains("LEAD_CONFLICTO|"))throw new ResponseStatusException(HttpStatus.CONFLICT,"No se pudo confirmar la solicitud.");
            throw new ResponseStatusException(HttpStatus.SERVICE_UNAVAILABLE,"No se pudo registrar la solicitud.");
        }
    }
}
