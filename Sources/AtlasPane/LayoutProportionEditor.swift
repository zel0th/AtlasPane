import SwiftUI
import AtlasPaneCore

/// Pure visual editor; changes only the preview, never the active window.
struct LayoutProportionEditor:View {
    let fraction:FractionFrame
    let change:(FractionFrame)->Void
    private var frame:FractionFrame{LayoutEditorGeometry.normalized(fraction)}
    var body:some View {
        VStack(alignment:.leading,spacing:9){
            LayoutGlyph(fraction:frame)
                .frame(maxWidth:260).frame(height:118).frame(maxWidth:.infinity)
                .accessibilityHidden(true)
            Text(L("Preview of the usable display area","Предпросмотр рабочей области экрана"))
                .font(.caption).foregroundStyle(.secondary)
                .frame(maxWidth:.infinity,alignment:.center)
            slider(.width,L("Width","Ширина"))
            slider(.height,L("Height","Высота"))
            slider(.x,L("From left edge","От левого края"))
            slider(.y,L("From top edge","От верхнего края"))
        }
        .accessibilityIdentifier("preferences.layouts.editor")
    }
    private func slider(_ dimension:LayoutDimension,_ title:String)->some View {
        let position=dimension == .x || dimension == .y
        let limit=position ? LayoutEditorGeometry.positionLimit(frame,dimension):1
        let minimum=position ? 0.0:LayoutEditorGeometry.minimum
        // Slider rejects a degenerate range. A maximized dimension has a
        // disabled position slider and an exact 0% label.
        let upper=max(minimum+0.01,limit)
        let value=LayoutEditorGeometry.value(frame,dimension)
        return VStack(alignment:.leading,spacing:3){
            HStack{
                Text(title).fixedSize(horizontal:false,vertical:true)
                Spacer(minLength:6)
                Text(value.formatted(.percent.precision(.fractionLength(0...1)))).monospacedDigit()
            }.font(.caption)
            Slider(value:Binding(get:{value},set:{change(LayoutEditorGeometry.adjusting(frame,dimension,to:$0))}),
                   in:minimum...upper,step:0.01)
                .disabled(position && limit<=0.000001)
                .accessibilityLabel(title)
                .accessibilityValue(value.formatted(.percent.precision(.fractionLength(0...1))))
                .accessibilityIdentifier("preferences.layouts."+dimension.rawValue)
        }
    }
}
