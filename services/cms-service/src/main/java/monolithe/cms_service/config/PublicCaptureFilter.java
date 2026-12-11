package monolithe.cms_service.config;

import jakarta.servlet.*;
import jakarta.servlet.http.*;
import org.springframework.core.Ordered;
import org.springframework.core.annotation.Order;
import org.springframework.stereotype.Component;
import org.springframework.web.filter.OncePerRequestFilter;
import java.io.*;
import java.nio.charset.StandardCharsets;
import java.util.HashMap;
import java.util.Set;

/** Bounded request body and per-instance rate limit before JSON deserialization. */
@Component
@Order(Ordered.HIGHEST_PRECEDENCE + 20)
public class PublicCaptureFilter extends OncePerRequestFilter {
    private static final Set<String> ROUTES=Set.of("/api/public/leads","/api/public/consultas");
    private static final int MAX_BODY=8192;
    private final HashMap<String,Integer> sources=new HashMap<>();
    private long minute=-1;
    private int total;
    private final java.util.concurrent.Semaphore concurrentes = new java.util.concurrent.Semaphore(4);

    private synchronized boolean permitted(String source){
        long current=System.currentTimeMillis()/60000L;
        if(current!=minute){minute=current;total=0;sources.clear();}
        if(total>=60||sources.getOrDefault(source,0)>=20)return false;
        total++;sources.merge(source,1,Integer::sum);
        return true;
    }

    @Override protected boolean shouldNotFilter(HttpServletRequest req){
        return !"POST".equals(req.getMethod())||!ROUTES.contains(req.getServletPath().isEmpty()?req.getRequestURI().substring(req.getContextPath().length()):req.getServletPath());
    }

    @Override protected void doFilterInternal(HttpServletRequest req,HttpServletResponse res,FilterChain chain)
            throws ServletException,IOException {
        if(!concurrentes.tryAcquire()){res.setHeader("Retry-After","5");res.sendError(429);return;}
        try {
        if(!permitted(req.getRemoteAddr())){res.setHeader("Retry-After","60");res.sendError(429);return;}
        if(req.getContentLengthLong()>MAX_BODY){res.sendError(413);return;}
        byte[] body=req.getInputStream().readNBytes(MAX_BODY+1);
        if(body.length>MAX_BODY){res.sendError(413);return;}
        HttpServletRequestWrapper wrapped=new HttpServletRequestWrapper(req){
            @Override public int getContentLength(){return body.length;}
            @Override public long getContentLengthLong(){return body.length;}
            @Override public ServletInputStream getInputStream(){
                ByteArrayInputStream in=new ByteArrayInputStream(body);
                return new ServletInputStream(){
                    @Override public int read(){return in.read();}
                    @Override public int read(byte[] b,int off,int len){return in.read(b,off,len);}
                    @Override public boolean isFinished(){return in.available()==0;}
                    @Override public boolean isReady(){return true;}
                    @Override public void setReadListener(ReadListener listener){throw new UnsupportedOperationException("Synchronous JSON endpoint");}
                };
            }
            @Override public BufferedReader getReader(){return new BufferedReader(new InputStreamReader(getInputStream(),StandardCharsets.UTF_8));}
        };
        chain.doFilter(wrapped,res);
        } finally { concurrentes.release(); }
    }
}
