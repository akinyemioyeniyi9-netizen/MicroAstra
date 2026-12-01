package com.microastra.foundation

// Relative viewport transform only; never optical magnification or angular resolution.
data class TelescopeDisplay(val zoom:Float=1f,val x:Float=0f,val y:Float=0f){
    init {require(zoom.isFinite()&&zoom in 1f..4f&&x.isFinite()&&y.isFinite()&&kotlin.math.abs(x)<=limit(zoom)&&kotlin.math.abs(y)<=limit(zoom))}
    fun zoomBy(delta:Float):TelescopeDisplay{
        require(delta.isFinite())
        val z=(zoom+delta).coerceIn(1f,4f)
        // Canonical positive zero at fit: Kotlin data-class Float equality distinguishes signed zero.
        if(z==1f)return TelescopeDisplay()
        val bound=limit(z)
        return TelescopeDisplay(z,x.coerceIn(-bound,bound),y.coerceIn(-bound,bound))
    }
    fun pan(dx:Float,dy:Float):TelescopeDisplay{
        require(dx.isFinite()&&dy.isFinite())
        if(zoom==1f)return TelescopeDisplay()
        val bound=limit(zoom)
        return copy(x=(x+dx).coerceIn(-bound,bound),y=(y+dy).coerceIn(-bound,bound))
    }
    companion object {fun limit(zoom:Float)=(zoom-1f)/2f}
}
enum class TelescopeTarget { TERRESTRIAL, SOLAR, UNKNOWN }
object TelescopeSafety {
    // A planning classification is not a detector or permission to open a camera.
    fun eligibleForPlanning(target:TelescopeTarget,acknowledged:Boolean)=target==TelescopeTarget.TERRESTRIAL&&acknowledged
    fun liveAvailable():Boolean=false
}
