package monolithe.cms_service.controller;

import jakarta.servlet.http.HttpServletRequest;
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
    private static final int MAX_PER_MINUTE=60;
    private long minute=-1;
    private int total;
    private final java.util.HashMap<String,Integer> sources=new java.util.HashMap<>();

    // Bounded per-process defense. Do not trust spoofable X-Forwarded-For.
    private synchronized void checkRate(String source) {
        long current=System.currentTimeMillis()/60000L;
        if(current!=minute){minute=current;total=0;sources.clear();}
        if(total>=MAX_PER_MINUTE || sources.getOrDefault(source,0)>=20)
            throw new ResponseStatusException(HttpStatus.TOO_MANY_REQUESTS,"Demasiadas solicitudes.");
        total++;sources.merge(source,1,Integer::sum);
    }

    @PostMapping(consumes=MediaType.APPLICATION_JSON_VALUE,produces=MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<Map<String,Boolean>> registrar(@Valid @RequestBody LeadWebRequest data,HttpServletRequest request){
        checkRate(request.getRemoteAddr());
        if(request.getContentLengthLong()>8192)throw new ResponseStatusException(HttpStatus.PAYLOAD_TOO_LARGE,"Solicitud demasiado extensa.");
        String name=Normalizer.normalize(data.nombre().trim().replaceAll(" +"," "),Normalizer.Form.NFC);
        try{
            Boolean ok=jdbc.queryForObject(
                "SELECT sgi_captacion_privada.registrar_v1(CAST(? AS uuid),CAST(? AS text),CAST(? AS text),CAST(? AS bigint),CAST(? AS boolean),CAST(? AS text),CAST(? AS text),CAST(? AS text),CAST(? AS text),CAST(? AS text))",
                Boolean.class,data.idSolicitud(),name,data.telefono(),data.idProyecto(),data.autorizaContacto(),
                data.utmOrigen(),data.utmMedio(),data.utmCampana(),data.utmContenido(),data.utmTermino());
            if(!Boolean.TRUE.equals(ok))throw new ResponseStatusException(HttpStatus.SERVICE_UNAVAILABLE,"No se confirmó la solicitud.");
            return ResponseEntity.status(HttpStatus.CREATED).cacheControl(CacheControl.noStore()).body(Map.of("recibido",true));
        }catch(DataAccessException ex){
            String m=ex.getMostSpecificCause().getMessage();
            if(m!=null&&m.contains("LEAD_LIMITE|"))throw new ResponseStatusException(HttpStatus.TOO_MANY_REQUESTS,"Demasiadas solicitudes.");
            if(m!=null&&m.contains("LEAD_INVALIDO|"))throw new ResponseStatusException(HttpStatus.BAD_REQUEST,"Revisa los datos enviados.");
            if(m!=null&&m.contains("LEAD_CONFLICTO|"))throw new ResponseStatusException(HttpStatus.CONFLICT,"No se pudo confirmar la solicitud.");
            throw new ResponseStatusException(HttpStatus.SERVICE_UNAVAILABLE,"No se pudo registrar la solicitud.");
        }
    }
}
