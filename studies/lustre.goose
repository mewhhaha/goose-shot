// Emissive rim shared by Aegis and Wayfinder.
namespace lustre;
import shot from "../src";

fn glow(g: shader::Graph&) -> i32 {
    let n = shader::op(g,shader::Op.Normal);
    let eye = shader::op(g,shader::Op.View);
    let cosine = shader::op(g,shader::Op.Dot,n,eye);
    let facing = shader::op(g,shader::Op.Saturate,cosine);
    let edge = shader::op(g,shader::Op.Invert,facing);
    let width = shader::input(g,shader::Parameter { "width",shader::Kind.Scalar,rgb(0.42) });
    let gain = shader::op(g,shader::Op.Invert,width);
    let six = shader::scalar(g,6);
    let slope = shader::op(g,shader::Op.Multiply,gain,six);
    let k = shader::scalar(g,0.82);
    let exponent = shader::op(g,shader::Op.Add,slope,k);
    let weight = shader::op(g,shader::Op.Power,edge,exponent);
    let rim = shader::input(g,shader::Parameter { "rim",shader::Kind.Color,v(0.22,1.52,1.73) });
    shader::op(g,shader::Op.Multiply,rim,weight)
}
